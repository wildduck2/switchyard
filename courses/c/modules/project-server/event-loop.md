---
id: event-loop
title: "The event loop"
summary: "Replace the one-client-at-a-time server with an epoll reactor: nonblocking sockets, a buffer per client, and one thread serving many connections at once."
minutes: 24
objectives:
  - "Drive many client sockets from one thread with a nonblocking epoll loop"
  - "Give each connection its own input and output buffer so partial frames survive"
  - "Arm EPOLLOUT only when a reply is waiting, so the loop never spins"
sources:
  - title: "epoll(7)"
    url: https://man7.org/linux/man-pages/man7/epoll.7.html
  - title: "epoll_ctl(2)"
    url: https://man7.org/linux/man-pages/man2/epoll_ctl.2.html
  - title: "accept4(2)"
    url: https://man7.org/linux/man-pages/man2/accept4.2.html
resources:
  - title: "Redis: the event loop (ae.c)"
    url: https://github.com/redis/redis/blob/unstable/src/ae.c
    kind: reference
    note: "The reactor the real Redis runs on, the same ideas made portable across epoll, kqueue and select."
---

Last lesson's server served one client start to finish before looking at the next. One slow
client, and everyone else waits at the door. The real Redis serves tens of thousands of
connections from a single thread, and the trick is not threads. It is *readiness notification*.
You ask the kernel which sockets have data right now, work only those, and return to ask again.
That is a *reactor*, and on Linux it is built on *epoll*. This lesson rebuilds `main.c` as an
epoll loop, and the parser and the commands you write in later lessons hang off it unchanged.

## Nonblocking sockets and one interest list

Two things make the loop work. First, every socket is nonblocking, so a `read` that would wait
returns `EAGAIN` instead of parking the thread, and one stalled client never freezes the loop.
Second, an *epoll instance* holds an interest list of file descriptors, and `epoll_wait` sleeps
until one or more are ready, then hands back just those. The listening socket goes in the list
too, so a new connection is one more readable descriptor. In the finished `main.c`:

```c
int epfd = epoll_create1(0);
struct epoll_event ev = { .events = EPOLLIN, .data.fd = lfd };
epoll_ctl(epfd, EPOLL_CTL_ADD, lfd, &ev);   /* watch the listener for new connections */
```

Each connection gets a `client` struct, holding its fd, the bytes read but not yet parsed, the
reply bytes not yet written, and, for the pub/sub lesson, its subscriptions. The two buffers
matter most, because TCP is a byte stream with no message boundaries. A `read` can deliver half a
frame, or three and a half frames. The input buffer holds whatever has arrived, and the parser
consumes whole frames and leaves the rest for the next `read`. `server.h` declares it, shown here
without most of its comments:

```c
typedef struct client {
    int    fd;
    buffer in;          /* received, awaiting a complete frame */
    buffer out;         /* replies, awaiting the socket */
    dict  *channels;
    bool   want_write;
    bool   closing;
} client;
```

Allocate the client with `calloc`, not `malloc`. A buffer whose `cap` and `len` start as garbage
is the fastest way to crash, as the Mistakes box shows.

## The loop

Each turn of the loop is one `epoll_wait`, then a pass over the ready descriptors. A ready
listener means accept everything pending, and any other ready fd means read what is there, parse
whole frames, and buffer the replies. This is the loop in `main.c` cut down to its shape, with
`...` where the read loop goes:

```c
for (;;) {
    int n = epoll_wait(epfd, events, 64, 100);   /* 100 ms so active expiry still ticks */
    for (int i = 0; i < n; i++) {
        int fd = events[i].data.fd;
        if (fd == lfd) {
            for (;;) {
                int cfd = accept(lfd, nullptr, nullptr);
                if (cfd < 0) break;              /* EAGAIN: no more pending connections */
                set_nonblock(cfd);
                client *c = calloc(1, sizeof *c);
                c->fd = cfd;
                hub_put(&g_hub, c);
                struct epoll_event cev = { .events = EPOLLIN, .data.fd = cfd };
                epoll_ctl(epfd, EPOLL_CTL_ADD, cfd, &cev);
            }
            continue;
        }
        client *c = hub_get(&g_hub, fd);
        if (events[i].events & EPOLLIN) {
            /* read until EAGAIN, append to c->in, then run every whole frame */
            ...
            process_input(c);
        }
        if (events[i].events & EPOLLOUT) { /* write c->out until EAGAIN */ }
        update_events(epfd, c);            /* arm EPOLLOUT only if c->out still has bytes */
    }
}
```

`process_input` is the partial-frame logic. It calls `resp_parse` at the current offset, a `0`
return means stop and keep the bytes for next time, and a positive return means dispatch the
command and advance. The reply is appended to `c->out`, and you write it when the socket is
ready.

The last detail keeps the loop honest. epoll here is *level-triggered*. It reports a socket as
writable every time it is writable, which is almost always. Register `EPOLLOUT` permanently and
`epoll_wait` returns instantly forever, pinning a core at 100%. So you arm `EPOLLOUT` only while
`c->out` has unsent bytes and disarm it the moment it drains:

```c
static void update_events(int epfd, client *c) {
    struct epoll_event ev = { .data.fd = c->fd };
    ev.events = EPOLLIN | (c->out.len ? EPOLLOUT : 0);
    epoll_ctl(epfd, EPOLL_CTL_MOD, c->fd, &ev);
}
```

## It serves everyone at once

With the task below finished, build with `cy-build .` and start the server in the background.
Three commands on one connection, a pipelined batch, and twenty clients at once all get their
answers from one thread:

```console
$ ./prog 7702 &
[1] 82246
listening on 127.0.0.1:7702
$ printf 'ping\nping\necho buffered\n' | redis-cli -p 7702
PONG
PONG
"buffered"
$ printf 'PING\r\nPING\r\nECHO buffered\r\n' | redis-cli -p 7702 --pipe
All data transferred. Waiting for the last reply...
Last reply received from server.
errors: 0, replies: 3
$ (for n in $(seq 1 20); do redis-cli -p 7702 ping & done; wait) | sort | uniq -c
     20 PONG
$ kill %1
[1]  + 82246 terminated  ./prog 7702
```

The first `redis-cli` reads its commands from the pipe and runs them over one connection, but it
sends each one and waits for its reply before sending the next, so the server only ever sees one
frame per read. `--pipe` is the real test of the input buffer. It takes raw commands, here in the
inline form, writes them all in one go, then sends one more `ECHO` with a random marker and waits
for it to come back. All three arrive in a single `read`, and `replies: 3` means the loop ran every
frame in the buffer, not only the first. In the last command the twenty clients run in a subshell,
so zsh prints no job lines for them, and `uniq -c` counts twenty `PONG` replies.

No threads, no locks, no per-client stack. The whole server is one loop over ready descriptors,
and every data type you add from here is just more work to do inside it.

```quiz
id: loop-epollout-spin
question: "Your epoll loop registers each client for `EPOLLIN | EPOLLOUT` once, at accept, and never changes it. The server works but burns a full CPU core while idle. Why?"
options:
  - text: "Level-triggered epoll reports the socket writable on every wait because its send buffer is almost always empty, so `epoll_wait` returns immediately in a tight loop."
    correct: true
    why: "A socket with room to write is 'ready for EPOLLOUT' continuously, so asking to be told so spins the loop. Arm EPOLLOUT only when you have bytes to send."
  - text: "`epoll_wait` with a 100 ms timeout polls 10 times a second, which uses a whole core."
    why: "A 100 ms timeout wakes rarely and costs almost nothing. The spin comes from EPOLLOUT being ready every time."
  - text: "Nonblocking sockets busy-wait by design."
    why: "Nonblocking means a call returns EAGAIN instead of sleeping. The loop still sleeps in epoll_wait unless something is always ready."
  - text: "The listening socket is readable constantly."
    why: "The listener is readable only when a connection is pending, which is rare. EPOLLOUT on idle clients is the culprit."
explain: "With level-triggered epoll, a writable socket fires EPOLLOUT every wait. Register EPOLLOUT only while a client has unsent bytes, and remove it when the buffer drains."
```

```quiz
id: loop-partial-frame
question: "A client sends `*1\\r\\n$4\\r\\nPI` in one packet and `NG\\r\\n` in the next. What must the loop do so the command still runs?"
options:
  - text: "Append each read to the client's input buffer and parse again from the start of the unconsumed bytes. The first parse returns 0, and the second completes the frame."
    correct: true
    why: "TCP has no message boundaries, so the loop buffers bytes and the parser decides when a whole frame is present."
  - text: "Discard the first packet as malformed and wait for a complete one."
    why: "The first packet is incomplete, not malformed, and discarding it loses the command. The parser returns 0 to mean 'keep these bytes'."
  - text: "Block in a second `read` until the rest of the frame arrives."
    why: "Blocking defeats the whole design, because one slow client would freeze every other connection."
  - text: "Reply with an error so the client resends."
    why: "RESP has no resend. The loop keeps the partial bytes and parses again after the next read."
explain: "Each connection owns an input buffer. The loop appends every read to it and calls the parser, which consumes whole frames and returns 0 when the remainder has not arrived. Nothing is lost across reads."
```

```task
id: build-event-loop
title: Write the epoll event loop
goal: |
  In `~/lab/project-server/server`, the whole server is built except `main.c`, which is a stub
  that exits. Write the event loop:

  - a nonblocking listening socket added to an epoll instance
  - when the listener is readable, `accept` every pending connection, set it nonblocking, make a
    `calloc`'d `client`, and register it for `EPOLLIN`
  - when a client is readable, read until `EAGAIN` into `c->in`, then run every whole frame with
    `resp_parse` and `command_dispatch`, appending replies to `c->out`
  - write `c->out` when the socket is writable, and arm `EPOLLOUT` only while it has bytes

  The parser, the keyspace and the `PING` and `ECHO` commands are already there. The check starts
  your server, sends it several commands on one connection, a pipelined batch in a single write,
  and many clients at once.
hints:
  - "`calloc` the client so `in` and `out` start as empty buffers, never garbage."
  - "In `process_input`, loop `resp_parse` at an offset, stop on a 0 return, and dispatch on a positive one."
  - "Keep EPOLLOUT off until `c->out.len` is non-zero, or the loop spins at 100% CPU."
folder: /home/learner/lab/project-server/server
setup: |
  @include shared/event-loop.sh
  prepare_event_loop
checks:
  - name: the server builds clean
    run: cy-build /home/learner/lab/project-server/server
    expect: ok
  - name: it serves several commands on one connection, a pipelined batch, and many clients at once
    run: |
      D=/home/learner/lab/project-server/server
      cy-build "$D" >/dev/null 2>&1
      "$D/prog" 7702 >/dev/null 2>&1 &
      p=$!
      i=0; while [ $i -lt 30 ]; do redis-cli -p 7702 ping 2>/dev/null | grep -q PONG && break; i=$((i+1)); sleep 0.1; done
      printf 'ping\nping\necho buffered\n' | redis-cli -p 7702
      printf 'PING\r\nPING\r\nECHO buffered\r\n' | redis-cli -p 7702 --pipe --pipe-timeout 5 2>/dev/null | tail -1
      pids=""
      for n in $(seq 1 20); do redis-cli -p 7702 ping >/tmp/el_$n.out 2>&1 & pids="$pids $!"; done
      for q in $pids; do wait $q; done
      cat /tmp/el_*.out | grep -c PONG
      rm -f /tmp/el_*.out
      kill $p 2>/dev/null
    expect: |
      PONG
      PONG
      buffered
      errors: 0, replies: 3
      20
solution: |
  @include shared/event-loop.sh
  solve_event_loop
  cd /home/learner/lab/project-server/server && cy-build .
```

````mistakes
Allocate the client with `malloc(sizeof *c)` instead of `calloc` on line 129 of the finished
`main.c`, and every field but `fd` starts as whatever the allocator left there. `cy-build` has no
sanitizers, so build the folder with them,
`gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined *.c -o prog-asan`, start
`./prog-asan 7712` and send it one `redis-cli -p 7712 ping`. The client gets
`Error: Server closed the connection`, and the server prints:

```console
listening on 127.0.0.1:7712
main.c:167:18: runtime error: load of value 190, which is not a valid value for type '_Bool'
=================================================================
==82030==ERROR: AddressSanitizer: requested allocation size 0xfafafafafafafaf8 (0xfafafafafafb0af8 after adjustments for alignment, red zones etc.) exceeds maximum supported size of 0x10000000000 (thread T0)
    #0 0xffffb46864e0 in realloc ../../../../src/libsanitizer/asan/asan_malloc_linux.cpp:81
    #1 0xaaaacb256d58 in buf_reserve /home/learner/lab/project-server/server/resp.c:13
    #2 0xaaaacb256e7c in buf_append /home/learner/lab/project-server/server/resp.c:21
    #3 0xaaaacb255f0c in main /home/learner/lab/project-server/server/main.c:145
…
SUMMARY: AddressSanitizer: allocation-size-too-big /home/learner/lab/project-server/server/resp.c:13 in buf_reserve
==82030==ABORTING
```

The cut lines are three C library frames below `main`, a blank line, and a hint about
`allocator_may_return_null`. ASan fills fresh `malloc` memory with the byte 0xbe, which is 190.
The first error comes from the flush pass at the bottom of the loop, line 167, which reads each
client's `want_write` right after the accept and finds 190 in a `bool`. On the next turn the
client's bytes arrive, and line 145 appends them to `c->in`, whose `len` and `cap` are both
0xbebebebebebebebe. `buf_reserve` doubles the capacity until it fits. The first doubling wraps
around 64 bits to 0x7d7d7d7d7d7d7d7c, the second gives 0xfafafafafafafaf8, and `realloc` is asked
for that. `calloc(1, sizeof *c)` zeroes the whole struct, which is exactly the empty-buffer,
no-channels, not-closing starting state a new connection needs.
````
