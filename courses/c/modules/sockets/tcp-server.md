---
id: tcp-server
title: A TCP server
summary: "Bind a listening socket, accept connections one at a time, and set SO_REUSEADDR so a restart does not fail."
minutes: 18
objectives:
  - Create a listening socket with bind and listen
  - Accept clients in a loop and serve them one at a time
  - Set SO_REUSEADDR and explain the restart failure it prevents
sources:
  - title: "bind(2) manual page"
    url: https://man7.org/linux/man-pages/man2/bind.2.html
  - title: "listen(2) manual page"
    url: https://man7.org/linux/man-pages/man2/listen.2.html
  - title: "accept(2) manual page"
    url: https://man7.org/linux/man-pages/man2/accept.2.html
resources:
  - title: "socket(7) manual page"
    url: https://man7.org/linux/man-pages/man7/socket.7.html
    kind: reference
    note: The socket options this lesson uses, including SO_REUSEADDR, in one place.
  - title: "Beej's Guide to Network Programming: a simple stream server"
    url: https://beej.us/guide/bgnet/html/split/a-simple-stream-server.html
    kind: guide
    note: The same server flow, narrated line by line.
---

The client in the last lesson made one socket and pointed it at a server. A server does more
with its socket before any client arrives. It claims an address with `bind`, announces it is
open with `listen`, and then blocks in `accept` until a client connects. `accept` hands back a
second socket, one connected to that client, and the original keeps listening. This lesson
writes that server and the small option that keeps it from failing on restart.

## bind, listen, accept

The listening socket is made the same way as a client's, but with `AI_PASSIVE` in the hints
so `getaddrinfo` returns an address suitable for `bind`. With the host set to `NULL`, that
address means "every interface on this machine". This is `server.c`:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <unistd.h>
#include <sys/socket.h>
#include <netdb.h>

int main(void) {
    struct addrinfo hints = {0}, *res;
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_STREAM;
    hints.ai_flags = AI_PASSIVE;            // "I will bind this, not connect it"
    int rc = getaddrinfo(NULL, "9100", &hints, &res);
    if (rc != 0) { fprintf(stderr, "getaddrinfo: %s\n", gai_strerror(rc)); return 1; }

    int lfd = socket(res->ai_family, res->ai_socktype, res->ai_protocol);
    if (lfd < 0) { perror("socket"); return 1; }
    int yes = 1;
    setsockopt(lfd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof yes);
    if (bind(lfd, res->ai_addr, res->ai_addrlen) < 0) { perror("bind"); return 1; }
    freeaddrinfo(res);
    if (listen(lfd, 16) < 0) { perror("listen"); return 1; }

    for (int i = 1; i <= 2; i++) {          // serve two clients, one at a time
        int cfd = accept(lfd, NULL, NULL);  // blocks until a client connects
        if (cfd < 0) { perror("accept"); return 1; }
        char line[64];
        int n = snprintf(line, sizeof line, "you are client %d\n", i);
        write(cfd, line, n);
        close(cfd);                         // done with this client
    }
    close(lfd);
    return 0;
}
```

Start it in the background and connect twice. `nc 127.0.0.1 9100` is netcat as a client,
printing whatever the server sends, and `-d` tells it not to read its own standard input, so
it only listens:

```console
$ gcc -std=c23 -Wall -Wextra server.c -o server
$ (./server &) ; sleep 0.2; nc -d 127.0.0.1 9100; nc -d 127.0.0.1 9100
you are client 1
you are client 2
```

After the second client, the loop ends and the server exits on its own.

Three calls carry the whole server after `socket`. `bind` attaches the socket to a local
address, here port 9100 on every interface. `listen` turns the socket into a *passive* socket
and gives it a queue, and the `16` is the *backlog*, how many connections the kernel may hold
waiting while you are busy with one. `accept` removes one waiting connection and returns a
brand-new descriptor connected to that client, leaving `lfd` free to accept the next. You
talk to the client over `cfd` and close it, and `lfd` lives on. That is why there are two
descriptors, one to listen, one per conversation.

## One client at a time

The `for` loop is the simplest server shape there is. Accept a client, serve it to
completion, close it, accept the next. While you are serving client 1, client 2 waits in the
listen queue, which is exactly what the backlog is for. This is enough for a request-response
service where each client is quick, and it is all this module needs. Serving many clients at
once takes a different tool, an event loop, or a process or thread per client, and
[[event-driven-io]] covers the event loop. Do not reach for it here.

A real server loops forever, with `while (1)` around the accept, but a loop with no end is
something you can only run by hand, never in a check or a solution, because it never returns.
The programs here serve a fixed number of clients and exit, which is what makes them
gradable.

## SO_REUSEADDR and the restart that fails

`server.c` sets one socket option before `bind`, and it is there for a reason you can see.
`noreuse.c` is `server.c` without the two lines that set it, `int yes = 1;` and the
`setsockopt` call. Run it with two clients, then start it again at once:

```console
$ gcc -std=c23 -Wall -Wextra noreuse.c -o noreuse
$ (./noreuse &) ; sleep 0.2; nc -d 127.0.0.1 9100; nc -d 127.0.0.1 9100
you are client 1
you are client 2
$ ss -tan state time-wait '( sport = :9100 )'
Recv-Q Send-Q Local Address:Port Peer Address:Port
0      0          127.0.0.1:9100    127.0.0.1:45694
0      0          127.0.0.1:9100    127.0.0.1:45702
$ ./noreuse
bind: Address already in use
```

Nothing is listening on the port any more, so the refusal looks wrong. `ss` shows why. Its
`-t` asks for TCP sockets, `-a` for every state, `-n` for numbers instead of names, and the
filters keep only sockets in the TIME_WAIT state whose source port is 9100. The two
connections the server just closed are still there. The side that closes first, here the
server's `close(cfd)`, keeps each connection in *TIME_WAIT* for 60 seconds on Linux, so that
late packets from the old connection cannot be mistaken for a new one. While those entries
linger, a fresh `bind` to the same port is refused.

`SO_REUSEADDR`, a socket option set with `setsockopt`, tells the kernel to allow the bind
anyway. On Linux it has to be set on both sides of the clash. The TIME_WAIT entries inherit
it from the listening socket that accepted them, and the new socket asks for it before
`bind`. So a server that always sets it can restart over its own leftovers. Wait the 60
seconds out, then run `server` twice in a row:

```console
$ (./server &) ; sleep 0.2; nc -d 127.0.0.1 9100; nc -d 127.0.0.1 9100
you are client 1
you are client 2
$ (./server &) ; sleep 0.2; nc -d 127.0.0.1 9100; nc -d 127.0.0.1 9100
you are client 1
you are client 2
```

The second start bound the port while the first run's two connections were still in
TIME_WAIT. Every server sets the option the same way, after `socket` and before `bind`:

```c
int yes = 1;
setsockopt(lfd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof yes);
```

It does not weaken anything you care about on a server. It only means a restart need not
wait out TIME_WAIT. Leave it off, and your own program, restarted a second too soon, is the
thing that cannot bind. Two servers still cannot listen on the same port at once, because
the option never allows a bind over a socket that is listening.

```quiz
id: two-descriptors
question: "What does `accept` return, and what happens to the listening socket?"
options:
  - text: "A new descriptor connected to one client, while the listening socket stays open for the next accept."
    correct: true
    why: "accept pulls one connection off the queue and returns a fresh socket for it, leaving the listener listening."
  - text: "It reuses the listening descriptor, which is now connected to the client."
    why: "The listening socket is never connected to a client. accept returns a separate descriptor so the listener can keep accepting."
  - text: "The client's file descriptor number from the client process."
    why: "Descriptor numbers are per-process, so accept returns a new descriptor in the server, unrelated to the client's."
  - text: "0 on success, and you then read from the listening socket."
    why: "accept returns the connected socket's descriptor, or -1 on error, and you read from that, not from the listener."
explain: "`accept` removes a waiting connection and returns a new descriptor for it. The listening socket is passive and keeps accepting, and you serve each client over its own returned descriptor."
```

```quiz
id: reuseaddr-trace
question: "A server without `SO_REUSEADDR` is killed while clients were connected, then restarted within a second. What does `bind` do?"
options:
  - text: "It fails with `EADDRINUSE`, because the port is still held in TIME_WAIT."
    correct: true
    why: "A recently closed TCP connection sits in TIME_WAIT, and without SO_REUSEADDR a new bind to that port is refused for 60 seconds on Linux."
  - text: "It succeeds, because TIME_WAIT only blocks new connections, not binds."
    why: "TIME_WAIT blocks exactly the rebind, and new connections are not the issue here."
  - text: "It blocks until TIME_WAIT expires, then returns."
    why: "bind does not block. It returns -1 with EADDRINUSE right away."
  - text: "It crashes the program with SIGSEGV."
    why: "bind reports the problem through its return value and errno. No signal is involved."
explain: "The just-closed port is in TIME_WAIT, so `bind` returns `EADDRINUSE`. A server that sets `SO_REUSEADDR` before `bind`, on every run, can claim the port again immediately."
```

## Write the server

```task
id: serve-one-client
title: Bind, listen, accept, and greet one client
goal: |
  In `~/lab/sockets/server`, `harness.c` provides `client_child()`, which connects to
  `127.0.0.1:SERVER_PORT`, reads one line, and prints `client read: <line>`. Finish
  `main.c` so it builds a listening socket on `SERVER_PORT` with `SO_REUSEADDR`, binds
  and listens, then accepts one client and writes `welcome\n` to it. The forked child
  runs `client_child`, so the program prints exactly:

  ```
  client read: welcome
  ```

  `SERVER_PORT` is defined in `harness.h`. Build with `cy-build .`.
hints:
  - "Make the listening socket, then `setsockopt(lfd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof yes)` before `bind`."
  - "Use `getaddrinfo(NULL, SERVER_PORT, &hints, &res)` with `ai_flags = AI_PASSIVE` to get a bindable address."
  - "After `fork`, the parent does `accept`, `write(cfd, \"welcome\\n\", 8)` and `close`, and the child calls `client_child()`."
folder: /home/learner/lab/sockets/server
setup: |
  mkdir -p /home/learner/lab/sockets/server
  cd /home/learner/lab/sockets/server
  [ -f harness.h ] || cat > harness.h <<'H'
  #ifndef HARNESS_H
  #define HARNESS_H
  #define SERVER_PORT "9100"
  /* Connect to 127.0.0.1:SERVER_PORT, read one line, and print
     "client read: <line>". Call it in a forked child; it retries the connect
     briefly while the server comes up. */
  void client_child(void);
  #endif
  H
  [ -f harness.c ] || cat > harness.c <<'C'
  #define _GNU_SOURCE
  #include "harness.h"
  #include <stdio.h>
  #include <unistd.h>
  #include <time.h>
  #include <sys/socket.h>
  #include <netdb.h>

  void client_child(void) {
      struct addrinfo hints = {0}, *res;
      hints.ai_family = AF_INET;
      hints.ai_socktype = SOCK_STREAM;
      if (getaddrinfo("127.0.0.1", SERVER_PORT, &hints, &res) != 0) return;
      int fd = -1;
      for (int i = 0; i < 100; i++) {
          fd = socket(res->ai_family, res->ai_socktype, res->ai_protocol);
          if (connect(fd, res->ai_addr, res->ai_addrlen) == 0) break;
          close(fd); fd = -1;
          nanosleep(&(struct timespec){.tv_nsec = 5000000}, NULL);
      }
      freeaddrinfo(res);
      if (fd < 0) return;
      char buf[64];
      ssize_t n = read(fd, buf, sizeof buf - 1);
      if (n > 0) { buf[n] = '\0'; printf("client read: %s", buf); }
      close(fd);
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #define _GNU_SOURCE
  #include "harness.h"
  #include <unistd.h>
  #include <sys/wait.h>

  int main(void) {
      /* TODO: make a listening socket on SERVER_PORT with SO_REUSEADDR, bind and
         listen. Then fork: the child calls client_child(); the parent accepts one
         client and writes "welcome\n" to it. */
      pid_t pid = fork();
      if (pid == 0) { client_child(); return 0; }
      wait(NULL);
      return 0;
  }
  C
checks:
  - name: the server greets the client
    run: cy-run /home/learner/lab/sockets/server
    expect: "client read: welcome"
solution: |
  cd /home/learner/lab/sockets/server
  cat > main.c <<'C'
  #define _GNU_SOURCE
  #include "harness.h"
  #include <unistd.h>
  #include <sys/socket.h>
  #include <netdb.h>
  #include <sys/wait.h>

  int main(void) {
      struct addrinfo hints = {0}, *res;
      hints.ai_family = AF_INET;
      hints.ai_socktype = SOCK_STREAM;
      hints.ai_flags = AI_PASSIVE;
      getaddrinfo(NULL, SERVER_PORT, &hints, &res);
      int lfd = socket(res->ai_family, res->ai_socktype, res->ai_protocol);
      int yes = 1;
      setsockopt(lfd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof yes);
      bind(lfd, res->ai_addr, res->ai_addrlen);
      freeaddrinfo(res);
      listen(lfd, 16);

      pid_t pid = fork();
      if (pid == 0) { client_child(); return 0; }

      int cfd = accept(lfd, NULL, NULL);
      write(cfd, "welcome\n", 8);
      close(cfd);
      close(lfd);
      wait(NULL);
      return 0;
  }
  C
  cy-build .
```

````mistakes
The mistake that bites every new server author is leaving `SO_REUSEADDR` off and then
restarting too quickly, as `noreuse.c` did above:

```console
$ ./noreuse
bind: Address already in use
```

No other program has the port. Your own just-stopped server holds it in TIME_WAIT. Set
`SO_REUSEADDR` before `bind`, on every run, and the restart succeeds at once.

The quieter mistake is reading or writing the listening socket instead of the one `accept`
returned. `lfd` is never connected to a client, so a `read(lfd, ...)` fails at once with
`ENOTCONN`, which `perror` prints as "Transport endpoint is not connected", instead of
returning the client's bytes. The connected socket is the descriptor `accept` gave you. Keep the two straight. `lfd` only ever appears in `bind`, `listen` and `accept`,
and every `read`, `write` and `close` of client data uses `cfd`.
````
