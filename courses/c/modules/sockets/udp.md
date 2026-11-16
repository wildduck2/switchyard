---
id: udp
title: UDP
summary: "Send and receive datagrams with sendto and recvfrom, learn the sender's address from the packet, and know what UDP does not promise."
minutes: 16
objectives:
  - Send and receive datagrams with sendto and recvfrom
  - Reply to a client using the address recvfrom gives you
  - State what UDP does not guarantee and what a datagram boundary means
sources:
  - title: "udp(7) manual page"
    url: https://man7.org/linux/man-pages/man7/udp.7.html
  - title: "recvfrom and recv(2) manual page"
    url: https://man7.org/linux/man-pages/man2/recv.2.html
  - title: "sendto and send(2) manual page"
    url: https://man7.org/linux/man-pages/man2/send.2.html
resources:
  - title: "Beej's Guide to Network Programming: datagram sockets"
    url: https://beej.us/guide/bgnet/html/split/system-calls-or-bust.html
    kind: guide
    note: sendto and recvfrom with connectionless sockets, worked through.
---

TCP gave you a connection: `connect`, then a stream you `read` and `write`. **UDP**
(the User Datagram Protocol) gives you none of that. You make a `SOCK_DGRAM` socket and
send self-contained packets, called **datagrams**, each to an address you name on the
spot with `sendto`. There is no handshake, no connection, and no promise the packet
arrives. What you get in return is simplicity and message boundaries: one `sendto` is
one `recvfrom`, never split and never merged. This lesson sends a datagram and gets one
back, and is honest about what UDP leaves to you.

## sendto and recvfrom

The server binds a port as before, but never calls `listen` or `accept`: a datagram
socket does not connect. It just `recvfrom`s, which fills in the sender's address so it
can reply with `sendto`.

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <sys/wait.h>

int main(void) {
    int s = socket(AF_INET, SOCK_DGRAM, 0);      // DGRAM, not STREAM
    struct sockaddr_in a = {0};
    a.sin_family = AF_INET;
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    a.sin_port = 0;                              // let the OS pick a port
    bind(s, (struct sockaddr *)&a, sizeof a);
    socklen_t len = sizeof a;
    getsockname(s, (struct sockaddr *)&a, &len); // read back the chosen port

    pid_t pid = fork();
    if (pid == 0) {                              // the client
        char buf[64];
        struct sockaddr_in from;
        socklen_t fl = sizeof from;
        ssize_t n = recvfrom(s, buf, sizeof buf, 0,
                             (struct sockaddr *)&from, &fl);
        sendto(s, buf, n, 0, (struct sockaddr *)&from, fl);  // echo to the sender
        _exit(0);
    }
    int c = socket(AF_INET, SOCK_DGRAM, 0);
    sendto(c, "ping", 4, 0, (struct sockaddr *)&a, sizeof a);
    char buf[64];
    ssize_t n = recvfrom(c, buf, sizeof buf - 1, 0, NULL, NULL);
    buf[n] = '\0';
    printf("client sent 'ping', got back '%s'\n", buf);
    wait(NULL);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra udp.c -o udp
$ ./udp
client sent 'ping', got back 'ping'
```

**`sendto`** is `write` plus a destination: the last two arguments are the address and
its length, so every datagram can go somewhere different. **`recvfrom`** is `read` plus
a place to learn where the datagram came from: it fills the `struct sockaddr` you pass
and sets its length through the in-out `socklen_t`. That is how the server replies
without ever having connected: it answers to whatever address `recvfrom` reported. The
client here does not even bind; the kernel gives it a temporary port on its first
`sendto`, and the server's reply finds it there.

## What UDP does not promise

The echo above worked because loopback is perfect. Across a real network, UDP makes
none of the guarantees TCP does:

- **Delivery.** A datagram can be dropped and you are never told. If the reply never
  comes, your `recvfrom` simply waits.
- **Order.** Two datagrams can arrive in the other order, because each is routed on its
  own.
- **Uniqueness.** A datagram can be duplicated and delivered twice.

What UDP *does* promise is the datagram boundary. Unlike a stream, one `sendto` of 4
bytes is received as exactly one `recvfrom` of 4 bytes, so you never do the framing
work of the last lesson. The price is that the message must fit in one datagram, and if
your buffer is smaller than the datagram, the excess is thrown away, not kept for next
time:

```console
$ ./trunc
sent 100 bytes, recv returned 10; the rest is gone
```

A 100-byte datagram read into a 10-byte buffer gives you 10 bytes and discards the
other 90; the next `recvfrom` returns the *next* datagram, not the rest of this one.
This is the opposite of a stream's short read, where the rest waits for you. Size your
receive buffer for the largest datagram you expect.

```quiz
id: udp-boundary
question: "A UDP sender calls `sendto` three times with 10, 20 and 30 bytes. How does the receiver get them?"
options:
  - text: "Three `recvfrom` calls returning 10, 20 and 30 bytes, one datagram each."
    correct: true
    why: "UDP preserves datagram boundaries: one sendto is one recvfrom, never split or merged."
  - text: "One `recvfrom` returning 60 bytes, since the socket concatenates them."
    why: "That is stream behavior. UDP keeps each datagram separate; a recvfrom returns one datagram."
  - text: "Up to 60 bytes per `recvfrom`, chopped however the kernel likes."
    why: "UDP does not chop or merge datagrams; each recvfrom yields exactly one sendto's bytes."
  - text: "Three `recvfrom` calls, but possibly reordered or with one missing."
    correct: true
    why: "UDP does not guarantee order or delivery, so reordering or loss is possible even though boundaries are preserved."
explain: "UDP preserves message boundaries, so each `recvfrom` returns one whole datagram. It does not guarantee order or delivery, so datagrams may arrive reordered or not at all."
```

```quiz
id: udp-truncation-trace
question: "A 100-byte datagram arrives and you call `recvfrom(s, buf, 10, ...)`. What do you get, and where are the other 90 bytes?"
options:
  - text: "10 bytes; the other 90 are discarded, and the next `recvfrom` returns the next datagram."
    correct: true
    why: "A datagram read into too small a buffer is truncated; the unread bytes of that datagram are lost, not queued."
  - text: "10 bytes now, and the remaining 90 on the next `recvfrom`."
    why: "That is stream behavior. UDP does not keep the tail of a truncated datagram; it is dropped."
  - text: "All 100 bytes, because `recvfrom` grows the buffer as needed."
    why: "recvfrom never writes past the size you gave; it cannot grow your buffer."
  - text: "An error, because the buffer is too small."
    why: "By default recvfrom silently truncates and returns the count it delivered; it is not reported as an error."
explain: "A datagram larger than your buffer is truncated: you get what fits and the rest of that datagram is gone. Size the buffer for the largest datagram you expect."
```

## Write the datagram server

```task
id: udp-echo-server
title: Echo a datagram back to its sender
goal: |
  In `~/lab/sockets/udp`, `harness.c` provides `udp_client_child()`, which sends the
  datagram `ping` to `127.0.0.1:UDP_PORT` and prints `client got: <reply>`. Write
  `main.c` so it opens a `SOCK_DGRAM` socket, binds it to `UDP_PORT`, receives one
  datagram with `recvfrom`, and sends the same bytes back to whoever sent them. The
  program then prints exactly:

  ```
  client got: ping
  ```

  `UDP_PORT` is in `harness.h`. Build with `cy-build .`.
hints:
  - "A UDP server does not `listen` or `accept`; it just `bind`s and then `recvfrom`s."
  - "`recvfrom(s, buf, sizeof buf, 0, (struct sockaddr *)&from, &fl)` fills `from` with the sender's address; `fl` starts at `sizeof from`."
  - "Reply with `sendto(s, buf, n, 0, (struct sockaddr *)&from, fl)` using the `n` bytes and the `from` address."
folder: /home/learner/lab/sockets/udp
setup: |
  mkdir -p /home/learner/lab/sockets/udp
  cd /home/learner/lab/sockets/udp
  [ -f harness.h ] || cat > harness.h <<'H'
  #ifndef HARNESS_H
  #define HARNESS_H
  #define UDP_PORT "9200"
  /* Send the datagram "ping" to 127.0.0.1:UDP_PORT, wait for one reply (giving up
     after a couple of seconds), and print "client got: <reply>". Call it in a
     forked child. */
  void udp_client_child(void);
  #endif
  H
  [ -f harness.c ] || cat > harness.c <<'C'
  #define _GNU_SOURCE
  #include "harness.h"
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <unistd.h>
  #include <time.h>
  #include <sys/socket.h>
  #include <netinet/in.h>
  #include <arpa/inet.h>

  void udp_client_child(void) {
      nanosleep(&(struct timespec){.tv_nsec = 100000000}, NULL);
      int s = socket(AF_INET, SOCK_DGRAM, 0);
      struct timeval tv = { .tv_sec = 2 };
      setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
      struct sockaddr_in a = {0};
      a.sin_family = AF_INET;
      a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
      a.sin_port = htons((unsigned short)atoi(UDP_PORT));
      sendto(s, "ping", 4, 0, (struct sockaddr *)&a, sizeof a);
      char buf[64];
      ssize_t n = recvfrom(s, buf, sizeof buf - 1, 0, NULL, NULL);
      if (n > 0) { buf[n] = '\0'; printf("client got: %s\n", buf); }
      close(s);
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #define _GNU_SOURCE
  #include "harness.h"
  #include <unistd.h>
  #include <sys/wait.h>

  int main(void) {
      /* TODO: open a UDP socket, bind it to UDP_PORT, recvfrom one datagram,
         and sendto the same bytes back to the sender. */
      pid_t pid = fork();
      if (pid == 0) { udp_client_child(); return 0; }
      wait(NULL);
      return 0;
  }
  C
checks:
  - name: the server echoes the datagram back
    run: cy-run /home/learner/lab/sockets/udp
    expect: "client got: ping"
solution: |
  cd /home/learner/lab/sockets/udp
  cat > main.c <<'C'
  #define _GNU_SOURCE
  #include "harness.h"
  #include <stdlib.h>
  #include <unistd.h>
  #include <sys/socket.h>
  #include <netinet/in.h>
  #include <arpa/inet.h>
  #include <sys/wait.h>

  int main(void) {
      int s = socket(AF_INET, SOCK_DGRAM, 0);
      int yes = 1;
      setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof yes);
      struct sockaddr_in a = {0};
      a.sin_family = AF_INET;
      a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
      a.sin_port = htons((unsigned short)atoi(UDP_PORT));
      bind(s, (struct sockaddr *)&a, sizeof a);

      pid_t pid = fork();
      if (pid == 0) { udp_client_child(); return 0; }

      char buf[64];
      struct sockaddr_in from;
      socklen_t fl = sizeof from;
      ssize_t n = recvfrom(s, buf, sizeof buf, 0, (struct sockaddr *)&from, &fl);
      sendto(s, buf, n, 0, (struct sockaddr *)&from, fl);
      close(s);
      wait(NULL);
      return 0;
  }
  C
  cy-build .
```

````mistakes
The trap is carrying stream habits to UDP. People reach for `listen` and `accept` on a
datagram socket:

```console
$ ./server
accept: Operation not supported
```

A `SOCK_DGRAM` socket is never connected, so there is nothing to accept. A UDP server
binds and then loops on `recvfrom`; the sender's address comes from each `recvfrom`,
not from an accepted connection.

The other trap is assuming a reply will come. On a real network a datagram can vanish,
and a bare `recvfrom` then blocks forever. A client that cannot wait indefinitely sets
a receive timeout with `SO_RCVTIMEO`, as the harness here does, and treats a timed-out
`recvfrom` as "lost, try again" rather than a hard error.
````
