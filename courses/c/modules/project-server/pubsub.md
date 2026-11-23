---
id: pubsub
title: "Pub/sub"
summary: "Add publish and subscribe: a connection subscribes to channels, and a published message is pushed to every subscriber through the event loop, not pulled."
minutes: 22
objectives:
  - "Track each connection's subscribed channels in a per-client set"
  - "Deliver a published message by writing it into every subscriber's output buffer"
  - "Arm the loop to flush buffers a command wrote to on connections other than the sender"
sources:
  - title: "Redis pub/sub"
    url: https://redis.io/docs/latest/develop/interact/pubsub/
  - title: "write(2)"
    url: https://man7.org/linux/man-pages/man2/write.2.html
resources:
  - title: "Redis PUBLISH command"
    url: https://redis.io/docs/latest/commands/publish/
    kind: reference
    note: "The fire-and-forget delivery and subscriber-count return you reproduce here."
---

Every command so far answered the connection that sent it. Pub/sub breaks that. A `PUBLISH` from
one client causes a `message` to appear on other clients, the ones subscribed to the channel. This
is the first time a command writes to connections other than its sender, and it is where the
event loop's shape pays off. Messages are pushed, not pulled. The server writes to a subscriber's
socket when there is something to deliver, and the subscriber only reads.

## A subscription lives on the client

A connection that runs `SUBSCRIBE news sport` is now interested in two channels. That interest
lives on the client, as a set of channel names, the same member-is-the-key dict you built for sets.
The `client` struct in `server.h`, cut down to the fields that matter here:

```c
typedef struct client {
    int    fd;
    buffer in, out;
    dict  *channels;    /* subscribed channel names; nullptr until the first SUBSCRIBE */
    bool   want_write;
    ...
} client;
```

`SUBSCRIBE` adds each channel to the set and replies, per channel, with a three-element array of
the word `subscribe`, the channel, and the running count of subscriptions. `redis-cli subscribe`
then blocks, reading whatever the server pushes.

## PUBLISH reaches across connections

`PUBLISH channel message` is where delivery happens. The command writes nothing to its own reply
buffer beyond a count. Its work is to find every client subscribed to the channel and write a
`message` frame into their output buffers. The *hub*, the registry of live connections indexed by
fd, is how a command reaches other clients. The heart of `cmd_publish` in the finished
`commands.c`, where `ch` and `cl` are the channel name and its length:

```c
long long delivered = 0;
for (int fd = 0; fd < c->hub->cap; fd++) {
    client *sub = c->hub->by_fd[fd];
    if (!sub || !sub->channels) continue;
    dictval ignore;
    if (!dict_get(sub->channels, ch, cl, &ignore)) continue;   /* not subscribed here */
    reply_array(&sub->out, 3);
    reply_bulk(&sub->out, "message", 7);
    reply_bulk(&sub->out, ch, cl);
    reply_bulk(&sub->out, c->cmd->argv[2], c->cmd->argl[2]);
    sub->want_write = true;                                     /* the loop must flush this one */
    delivered++;
}
reply_int(OUT(c), delivered);
```

The `want_write` flag is the loop's hook. After each round of events, the loop flushes every
client whose `want_write` is set, arming `EPOLLOUT` if the write does not finish in one go. That is
why the finished loop in `main.c` has a pass over all clients. A message for a subscriber is
produced by a different connection's command, so the subscriber's buffer has to be flushed
outside its own read event. `PUBLISH` returns how many subscribers received the message, which is
also how a publisher learns a channel has no listeners.

To see it, finish the task below, start the server on port 7707, and open two terminals. In the
first, subscribe to `updates`, and leave a second subscriber on the same channel running
somewhere else, for example a third terminal. Then publish from the second terminal:

```console
$ redis-cli -p 7707 publish updates "deploy started"
(integer) 2
$ redis-cli -p 7707 publish nobody-here "hello?"
(integer) 0
```

Two subscribers were on `updates`, and none on `nobody-here`. The subscriber in the first terminal
sees the subscribe confirmation and then each message as it arrives:

```console
$ redis-cli -p 7707 subscribe updates
1) "subscribe"
2) "updates"
3) (integer) 1
1) "message"
2) "updates"
3) "deploy started"
```

Each reply is a three-element array, and `redis-cli` numbers its elements. The count in the
confirmation is this connection's own subscriptions, so it is 1 although two clients listen.
`redis-cli` keeps waiting for more until you press Ctrl-C.

Delivery is fire and forget. The server writes to the buffer and moves on, and the message is
delivered the moment it is published. A subscriber that reads slowly makes its output buffer
grow without limit here. Real Redis caps it, with the `client-output-buffer-limit pubsub`
setting, and disconnects a subscriber that falls too far behind.

```quiz
id: pubsub-push
question: "When a client runs `PUBLISH news hello`, how does the message reach a different client that ran `SUBSCRIBE news`?"
options:
  - text: "PUBLISH writes the message frame into the subscriber's output buffer and flags it for writing, and the loop then flushes that buffer to the subscriber's socket."
    correct: true
    why: "Delivery is a push. The publishing command reaches across connections through the hub and writes to the subscriber's buffer, which the loop sends."
  - text: "The subscriber polls the server for new messages on its channel."
    why: "Pub/sub is push, not poll. The subscriber only reads, and the server writes when a message is published."
  - text: "The message is stored under the channel key and the subscriber reads it with GET."
    why: "Published messages are not stored in the keyspace. They are delivered to connected subscribers and then gone."
  - text: "A thread per subscriber wakes up and sends the message."
    why: "The server is single-threaded, and PUBLISH writes to subscriber buffers in the same loop, with no threads involved."
explain: "PUBLISH finds each subscriber through the hub and writes a message frame into its output buffer, setting want_write. The single event loop then flushes those buffers. Delivery is a push driven by the publisher's command."
```

```quiz
id: pubsub-flush
question: "Why must the event loop flush output buffers in a pass over all clients, not only when a client's own socket becomes readable?"
options:
  - text: "A message for a subscriber is written by another connection's PUBLISH, so the subscriber's buffer has data to send even though the subscriber sent nothing."
    correct: true
    why: "The write to a subscriber's buffer happens during a different client's read event, so the subscriber must be flushed outside its own event."
  - text: "Flushing all clients every loop is faster than flushing one at a time."
    why: "Speed has nothing to do with it. A subscriber's buffer is filled by someone else's command, so it would otherwise never be flushed."
  - text: "epoll does not report writable sockets, so the loop must check them manually."
    why: "epoll does report EPOLLOUT. The all-clients pass exists because the buffer was filled outside the subscriber's own event, and the pass then arms EPOLLOUT."
  - text: "Each client can only be read or written once per loop, not both."
    why: "A client can be both read and written in a tick. The reason for the pass is cross-connection delivery."
explain: "PUBLISH fills a subscriber's buffer during the publisher's read event. The subscriber itself did nothing, so without a pass that flushes clients flagged want_write, the message would sit unsent until the subscriber happened to send something."
```

```task
id: build-pubsub
title: Implement SUBSCRIBE and PUBLISH
goal: |
  In `~/lab/project-server/server`, the client has a `channels` set and the loop already flushes
  clients flagged `want_write`, but the pub/sub commands in `commands.c` are stubs. Implement them:

  - `SUBSCRIBE`, which adds each channel to the client's `channels` set, creating it on first use,
    and replies per channel with `[subscribe, channel, count]`
  - `UNSUBSCRIBE`, which removes the named channels, or all of them if none are named, and replies
    per channel
  - `PUBLISH channel message`, which writes a `[message, channel, payload]` frame into the output
    buffer of every client subscribed to the channel, sets their `want_write`, and returns the
    number of subscribers reached

  The check runs a real subscriber under a timeout and publishes to it.
hints:
  - "Reach other clients through `c->hub->by_fd`, and skip fds with no client or no channels."
  - "A message frame is a 3-element array: `message`, the channel, the payload."
  - "Set `sub->want_write = true` after writing, or the loop never flushes the subscriber."
folder: /home/learner/lab/project-server/server
setup: |
  @include shared/pubsub.sh
  prepare_pubsub
checks:
  - name: the server builds clean
    run: cy-build /home/learner/lab/project-server/server
    expect: ok
  - name: a published message reaches a subscriber
    run: |
      D=/home/learner/lab/project-server/server
      cy-build "$D" >/dev/null 2>&1
      "$D/prog" 7707 >/dev/null 2>&1 &
      p=$!
      i=0; while [ $i -lt 30 ]; do redis-cli -p 7707 ping 2>/dev/null | grep -q PONG && break; i=$((i+1)); sleep 0.1; done
      rm -f /tmp/ps_sub.out
      timeout 3 redis-cli -p 7707 subscribe news > /tmp/ps_sub.out 2>&1 &
      j=0; while [ $j -lt 20 ]; do grep -q '^subscribe' /tmp/ps_sub.out && break; j=$((j+1)); sleep 0.1; done
      redis-cli -p 7707 publish news "hello world"
      redis-cli -p 7707 publish quiet nobody
      j=0; while [ $j -lt 20 ]; do grep -q '^message' /tmp/ps_sub.out && break; j=$((j+1)); sleep 0.1; done
      grep -A2 '^message' /tmp/ps_sub.out | head -3
      rm -f /tmp/ps_sub.out
      kill $p 2>/dev/null
    expect: |
      1
      0
      message
      news
      hello world
solution: |
  @include shared/pubsub.sh
  solve_pubsub
  cd /home/learner/lab/project-server/server && cy-build .
```

````mistakes
`PUBLISH` walks the client table by fd, and the bound is easy to get wrong. Write
`fd <= c->hub->cap` instead of `fd < c->hub->cap` on line 517 of the finished `commands.c`, and the
last iteration reads one slot past the end of the array. The redis-cli check cannot see it, so
build the folder with the sanitizers,
`gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined *.c -o prog-asan`, start
`./prog-asan 7717`, subscribe one client, and publish once. The publisher gets
`Error: Server closed the connection`, and the server prints:

```console
listening on 127.0.0.1:7717
=================================================================
==92358==ERROR: AddressSanitizer: heap-buffer-overflow on address 0xfcbfb8de00c0 at pc 0xaaaac6b7c0a4 bp 0xffffda70b610 sp 0xffffda70b600
READ of size 8 at 0xfcbfb8de00c0 thread T0
    #0 0xaaaac6b7c0a0 in cmd_publish /home/learner/lab/project-server/server/commands.c:518
…
0xfcbfb8de00c0 is located 0 bytes after 128-byte region [0xfcbfb8de0040,0xfcbfb8de00c0)
allocated by thread T0 here:
    #0 0xffffba7064e0 in realloc ../../../../src/libsanitizer/asan/asan_malloc_linux.cpp:81
    #1 0xaaaac6b866a8 in hub_put /home/learner/lab/project-server/server/main.c:31
…
SUMMARY: AddressSanitizer: heap-buffer-overflow /home/learner/lab/project-server/server/commands.c:518 in cmd_publish
…
```

The cut lines are the rest of each stack, down through `main`, and a map of the shadow memory
around the bad address. Line 518 is `client *sub = c->hub->by_fd[fd];`. `hub_put` grew `by_fd` to
128 bytes, 16 pointers, so slot 16 starts exactly where the block ends. `by_fd` has `cap` slots,
indices `0` to `cap - 1`, so the loop stops before `cap`. The same off-by-one hides in every "walk
an array by index" loop in C, and the sanitizer turns it from a once-in-a-while crash into a
precise line number the moment the code runs.
````
