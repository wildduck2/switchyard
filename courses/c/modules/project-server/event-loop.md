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
    note: "The reactor the real Redis runs on; the same ideas, portable across epoll, kqueue and select."
---

Last lesson's server served one client start to finish before looking at the next. One slow
client, and everyone else waits at the door. The real Redis serves tens of thousands of
connections from a single thread, and the trick is not threads: it is **readiness notification**.
You ask the kernel which sockets have data right now, work only those, and return to ask again.
That is a **reactor**, and on Linux it is built on **epoll**. This lesson rebuilds `main.c` as an
epoll loop; the parser and the commands you write in later lessons hang off it unchanged.

## Nonblocking sockets and one interest list

Two things make the loop work. First, every socket is **nonblocking**: a `read` that would wait
returns `EAGAIN` instead of parking the thread, so one stalled client never freezes the loop.
Second, an **epoll instance** holds an interest list of file descriptors; `epoll_wait` sleeps until
one or more are ready, then hands back just those. The listening socket goes in the list too, so a
new connection is simply another readable descriptor.

```c
int epfd = epoll_create1(0);
struct epoll_event ev = { .events = EPOLLIN, .data.fd = lfd };
epoll_ctl(epfd, EPOLL_CTL_ADD, lfd, &ev);   /* watch the listener for new connections */
```

Each connection gets a **client** struct: its fd, the bytes read but not yet parsed, the reply
bytes not yet written, and (later) its subscriptions. The two buffers are the heart of it, because
TCP is a byte stream with no message boundaries. A `read` can deliver half a frame, or three
frames and a half. The input buffer holds whatever has arrived; the parser consumes whole frames
and leaves the rest for the next `read`.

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

Allocate the client with `calloc`, not `malloc`: a buffer whose `cap` and `len` start as garbage
is the fastest way to crash, as the mistakes block shows.

## The loop

One `epoll_wait`, then a pass over the ready descriptors. The listener means *accept everything
pending*; any other fd means *read what is there, parse whole frames, buffer the replies*.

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

`process_input` is the partial-frame logic: call `resp_parse` at the current offset; a `0` return
means stop and keep the bytes for next time; a positive return means dispatch the command and
advance. The reply is appended to `c->out`, and you write it when the socket is ready.

The last detail keeps the loop honest. epoll here is **level-triggered**: it reports a socket as
writable *every* time it is writable, which is almost always. Register `EPOLLOUT` permanently and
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

Twenty clients hit the server at the same moment, and one thread answers all of them. In the same
breath, one connection sends three commands back to back, and the per-client buffer parses all
three from one read:

```console
$ printf 'ping\nping\necho buffered\n' | redis-cli -p 7702
PONG
PONG
buffered
$ for n in $(seq 1 20); do redis-cli -p 7702 ping & done; wait
... 20 PONGs ...
```

No threads, no locks, no per-client stack. The whole server is one loop over ready descriptors,
and every data type you add from here is just more work to do inside it.

```quiz
id: loop-epollout-spin
question: "Your epoll loop registers each client for `EPOLLIN | EPOLLOUT` once, at accept, and never changes it. The server works but burns a full CPU core while idle. Why?"
options:
  - text: "Level-triggered epoll reports the socket writable on every wait because its send buffer is almost always empty, so `epoll_wait` returns immediately in a tight loop."
    correct: true
    why: "A socket with room to write is 'ready for EPOLLOUT' continuously; asking to be told so spins the loop. Arm EPOLLOUT only when you have bytes to send."
  - text: "`epoll_wait` with a 100 ms timeout polls 10 times a second, which uses a whole core."
    why: "A 100 ms timeout wakes rarely and costs almost nothing; the spin comes from EPOLLOUT being ready every time."
  - text: "Nonblocking sockets busy-wait by design."
    why: "Nonblocking means a call returns EAGAIN instead of sleeping; the loop still sleeps in epoll_wait unless something is always ready."
  - text: "The listening socket is readable constantly."
    why: "The listener is readable only when a connection is pending, which is rare; EPOLLOUT on idle clients is the culprit."
explain: "With level-triggered epoll, a writable socket fires EPOLLOUT every wait. Register EPOLLOUT only while a client has unsent bytes, and remove it when the buffer drains."
```

```quiz
id: loop-partial-frame
question: "A client sends `*1\\r\\n$4\\r\\nPI` in one packet and `NG\\r\\n` in the next. What must the loop do so the command still runs?"
options:
  - text: "Append each read to the client's input buffer and re-parse from the start of the unconsumed bytes; the first parse returns 0, the second completes the frame."
    correct: true
    why: "TCP has no message boundaries, so the loop buffers bytes and lets the parser decide when a whole frame is present."
  - text: "Discard the first packet as malformed and wait for a complete one."
    why: "The first packet is incomplete, not malformed; discarding it loses the command. The parser returns 0 to mean 'keep these bytes'."
  - text: "Block in a second `read` until the rest of the frame arrives."
    why: "Blocking defeats the whole design; one slow client would freeze every other connection."
  - text: "Reply with an error so the client resends."
    why: "RESP has no resend; the loop simply keeps the partial bytes and parses again after the next read."
explain: "Each connection owns an input buffer. The loop appends every read to it and calls the parser, which consumes whole frames and returns 0 when the remainder has not arrived. Nothing is lost across reads."
```

```task
id: build-event-loop
title: Write the epoll event loop
goal: |
  In `~/lab/project-server/server`, the whole server is built except `main.c`, which is a stub
  that exits. Write the event loop:

  - a nonblocking listening socket added to an epoll instance;
  - on the listener being readable, `accept` every pending connection, set it nonblocking, make a
    `calloc`'d `client`, register it for `EPOLLIN`;
  - on a client being readable, read until `EAGAIN` into `c->in`, then run every whole frame with
    `resp_parse` and `command_dispatch`, appending replies to `c->out`;
  - write `c->out` when the socket is writable, and arm `EPOLLOUT` only while it has bytes.

  The parser, the keyspace and the `PING`/`ECHO` commands are already there. The check starts your
  server and hits it with many clients at once and with several commands on one connection.
hints:
  - "`calloc` the client so `in` and `out` start as empty buffers, never garbage."
  - "`process_input`: loop `resp_parse` at an offset; stop on a 0 return, dispatch on a positive one."
  - "Keep EPOLLOUT off until `c->out.len` is non-zero, or the loop spins at 100% CPU."
folder: /home/learner/lab/project-server/server
setup: |
  @include shared/event-loop.sh
  prepare_event_loop
checks:
  - name: the server builds clean
    run: cy-build /home/learner/lab/project-server/server
    expect: ok
  - name: it serves one connection's pipelined commands and many clients at once
    run: |
      D=/home/learner/lab/project-server/server
      cy-build "$D" >/dev/null 2>&1
      "$D/prog" 7702 >/dev/null 2>&1 &
      p=$!
      i=0; while [ $i -lt 30 ]; do redis-cli -p 7702 ping 2>/dev/null | grep -q PONG && break; i=$((i+1)); sleep 0.1; done
      printf 'ping\nping\necho buffered\n' | redis-cli -p 7702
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
      20
solution: |
  @include shared/event-loop.sh
  solve_event_loop
  cd /home/learner/lab/project-server/server && cy-build .
```

````mistakes
Allocate the client with `malloc` instead of `calloc`, and its `in` and `out` buffers start as
whatever was last on the heap. The first `buf_append` reads a garbage `cap` and a garbage `len`,
and the sanitizers catch it the instant the first client sends a byte:

```console
main.c:167:18: runtime error: load of value 190, which is not a valid value for type '_Bool'
==60458==ERROR: AddressSanitizer: requested allocation size 0xfafafafafafafaf8 ... exceeds maximum
SUMMARY: AddressSanitizer: allocation-size-too-big resp.c:13 in buf_reserve
```

The `0xfa` pattern is the sanitizer's fill for untouched heap: the buffer's `cap` was never set,
so `buf_reserve` tried to grow it to a nonsensical size. `calloc(1, sizeof *c)` zeroes the whole
struct, which is exactly the empty-buffer, no-channels, not-closing starting state a new
connection needs.
````
