---
id: tcp-client
title: A TCP client
summary: "Turn a host and a port into a connected socket with getaddrinfo, socket and connect, and read a line of reply."
minutes: 16
objectives:
  - Resolve a host and service into addresses with getaddrinfo and free the list
  - Open a socket and connect it, trying each address in turn
  - Enable the socket API under -std=c23 with a feature-test macro
sources:
  - title: "getaddrinfo(3) manual page"
    url: https://man7.org/linux/man-pages/man3/getaddrinfo.3.html
  - title: "connect(2) manual page"
    url: https://man7.org/linux/man-pages/man2/connect.2.html
  - title: "Beej's Guide to Network Programming"
    url: https://beej.us/guide/bgnet/
resources:
  - title: "socket(2) manual page"
    url: https://man7.org/linux/man-pages/man2/socket.2.html
    kind: reference
    note: The system call that makes the endpoint, and what its three arguments mean.
  - title: "feature_test_macros(7) manual page"
    url: https://man7.org/linux/man-pages/man7/feature_test_macros.7.html
    kind: reference
    note: Why a strict C23 build hides the POSIX networking functions until you ask for them.
---

A network connection is just a file descriptor you can `read` and `write`, the same
`int` you met in the descriptors module. What is new is how you get one. You do not
`open` a path; you name a machine and a service, let the system turn that name into an
address, make a **socket** (an endpoint for communication, created by the `socket`
call), and `connect` it. This lesson writes the client half of that: a program that
reaches a server on the loopback address and reads one line back.

## The socket API is POSIX, not ISO C

The functions in this module come from POSIX, not the C standard, so a strict C23
build hides them. Compile a program that calls `getaddrinfo` with nothing else and
the compiler cannot even see the types:

```console
$ gcc -std=c23 -Wall -Wextra nomacro.c -o x
nomacro.c: In function 'main':
nomacro.c:6:21: error: storage size of 'hints' isn't known
nomacro.c:7:5: error: implicit declaration of function 'getaddrinfo' [-Wimplicit-function-declaration]
```

Clang names the same two problems differently, which is worth seeing once so you
recognise either:

```console
$ clang -std=c23 -Wall -Wextra nomacro.c -o x
nomacro.c:6:21: error: variable has incomplete type 'struct addrinfo'
nomacro.c:7:5: error: use of undeclared identifier 'getaddrinfo'
2 errors generated.
```

The fix is a **feature-test macro**: a `#define` before any `#include` that tells the
headers which non-standard interfaces to expose. `_GNU_SOURCE` turns on everything
glibc offers, which includes the whole socket API, so put it on the first line of
every file in this module:

```c
#define _GNU_SOURCE
#include <sys/socket.h>
#include <netdb.h>
```

## getaddrinfo turns a name into addresses

You could fill in an address structure by hand, but then your code only speaks one
address family and you handle byte order yourself. **`getaddrinfo`** (the name-to-
address resolver) does both for you. You describe what you want in a `struct addrinfo`
of hints, and it hands back a linked list of ready-to-use addresses.

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <unistd.h>
#include <sys/socket.h>
#include <netdb.h>

int main(void) {
    struct addrinfo hints = {0}, *res;
    hints.ai_family = AF_INET;          // IPv4; AF_UNSPEC would allow either
    hints.ai_socktype = SOCK_STREAM;    // TCP, a byte stream

    int rc = getaddrinfo("127.0.0.1", "9000", &hints, &res);
    if (rc != 0) {
        fprintf(stderr, "getaddrinfo: %s\n", gai_strerror(rc));
        return 1;
    }

    int fd = socket(res->ai_family, res->ai_socktype, res->ai_protocol);
    connect(fd, res->ai_addr, res->ai_addrlen);
    freeaddrinfo(res);                  // the list is heap-allocated; free it

    char buf[256];
    ssize_t n = read(fd, buf, sizeof buf - 1);
    buf[n] = '\0';
    printf("client got: %s", buf);
    close(fd);
    return 0;
}
```

With a server listening on port 9000, the client prints what the server sent:

```console
$ gcc -std=c23 -Wall -Wextra client.c -o client
$ timeout 5 sh -c './server & sleep 0.2; ./client; wait'
client got: hello from the server
```

Read it top to bottom. `getaddrinfo` takes the host (`"127.0.0.1"`), the service
(`"9000"`, a port number or a name like `"http"`), the hints, and the address of a
`struct addrinfo *` it fills in. It returns `0` on success or a non-zero error code,
which is **not** an `errno`: you turn it into text with `gai_strerror`, not `perror`.
On success `res` points at the first address. `socket` makes an endpoint of the
family, type and protocol that address wants, and `connect` points it at the server.
Then it is an ordinary descriptor: `read`, `write`, `close`.

`freeaddrinfo` matters. The list `getaddrinfo` returns is allocated on the heap, so it
is yours to release, exactly like memory from `malloc`. Leak it in a long-running
program and you have the slow leak the memory module warned you about.

## Try every address, not just the first

`getaddrinfo` returns a *list* because a name can map to several addresses, and only
some may work. The robust client walks the list and keeps the first socket that
connects:

```c
int fd = -1;
for (struct addrinfo *p = res; p != NULL; p = p->ai_next) {
    fd = socket(p->ai_family, p->ai_socktype, p->ai_protocol);
    if (fd < 0) continue;               // this family is not available; try the next
    if (connect(fd, p->ai_addr, p->ai_addrlen) == 0) break;  // connected
    close(fd);                          // connect failed; close and try the next
    fd = -1;
}
if (fd < 0) { fprintf(stderr, "could not connect\n"); return 1; }
```

Each entry carries its own `ai_family`, `ai_socktype`, `ai_protocol`, `ai_addr` and
`ai_addrlen`, so you pass the entry's own fields to `socket` and `connect` and never
mix them. This same loop, unchanged, connects over IPv4 or IPv6 once you set
`ai_family` to `AF_UNSPEC`, which is the whole point of resolving through
`getaddrinfo` instead of building an address yourself. The byte-order lesson later in
this module returns to why that independence is worth having.

```quiz
id: gai-return
question: "`getaddrinfo` returns a non-zero value. How do you turn it into a message?"
options:
  - text: "`gai_strerror(rc)`, because its return code is not an errno."
    correct: true
    why: "getaddrinfo reports resolver errors through its own return value; gai_strerror maps those codes to text."
  - text: "`perror(\"getaddrinfo\")`, which prints the current errno."
    why: "The return value is not an errno; perror would print an unrelated message from whatever last set errno."
  - text: "`strerror(rc)`, the same table perror uses."
    why: "strerror maps errno values, not getaddrinfo's EAI_* codes; use gai_strerror."
  - text: "Check `errno` directly against `EAI_NONAME`."
    why: "The EAI_* codes are returned, not placed in errno; read the return value and pass it to gai_strerror."
explain: "`getaddrinfo` returns its own error codes (the EAI_* family). Translate them with `gai_strerror`; `errno`, `perror` and `strerror` are for system calls that fail by returning -1."
```

```quiz
id: gai-leak-trace
question: "A client calls `getaddrinfo` in a loop, once per request, and never calls `freeaddrinfo`. What happens over a long run?"
options:
  - text: "It leaks heap memory, a little on every request, because each returned list is never freed."
    correct: true
    why: "getaddrinfo allocates the addrinfo list on the heap; without freeaddrinfo each call's list leaks."
  - text: "Nothing; `getaddrinfo` reuses one static buffer, so there is nothing to free."
    why: "The list is heap-allocated per call, not a shared static buffer; it must be freed."
  - text: "It crashes on the second call because the list from the first is still in use."
    why: "A second call allocates a fresh list; the leak is silent, not a crash."
  - text: "The addresses go stale and `connect` starts failing."
    why: "Staleness is not the issue; the memory simply accumulates because it is never released."
explain: "The returned list is heap memory. Pair every successful `getaddrinfo` with a `freeaddrinfo`, or the program leaks a bit of heap on every call."
```

## Write the client

```task
id: connect-and-read
title: Connect to a server and read its reply
goal: |
  In `~/lab/sockets/client`, the file `harness.c` already starts a tiny server for
  you: `start_pong_server(port)` picks a free loopback port, writes it into `port`,
  and forks a child that answers one connection with `pong\n`. Write `main.c` so it
  resolves `127.0.0.1` on that port, connects, reads the reply, and prints exactly:

  ```
  server said: pong
  ```

  Begin the file with `#define _GNU_SOURCE`, and build with `cy-build .`.
hints:
  - "`getaddrinfo(\"127.0.0.1\", port, &hints, &res)` with `ai_family = AF_INET` and `ai_socktype = SOCK_STREAM`."
  - "Make the socket from `res->ai_family/ai_socktype/ai_protocol`, then `connect(fd, res->ai_addr, res->ai_addrlen)`."
  - "`read` into a buffer, terminate it with `'\\0'`, then `printf(\"server said: %s\", buf)`."
folder: /home/learner/lab/sockets/client
setup: |
  mkdir -p /home/learner/lab/sockets/client
  cd /home/learner/lab/sockets/client
  [ -f harness.h ] || cat > harness.h <<'H'
  #ifndef HARNESS_H
  #define HARNESS_H
  /* Pick a free loopback port, write it into port (6 bytes is enough), and fork a
     child that accepts one connection, writes "pong\n", and exits. Returns 0 or -1. */
  int start_pong_server(char *port);
  #endif
  H
  [ -f harness.c ] || cat > harness.c <<'C'
  #define _GNU_SOURCE
  #include "harness.h"
  #include <stdio.h>
  #include <unistd.h>
  #include <fcntl.h>
  #include <sys/socket.h>
  #include <netinet/in.h>
  #include <arpa/inet.h>

  int start_pong_server(char *port) {
      int lfd = socket(AF_INET, SOCK_STREAM, 0);
      if (lfd < 0) return -1;
      int yes = 1;
      setsockopt(lfd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof yes);
      struct sockaddr_in a = {0};
      a.sin_family = AF_INET;
      a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
      a.sin_port = 0;
      if (bind(lfd, (struct sockaddr *)&a, sizeof a) < 0) return -1;
      socklen_t len = sizeof a;
      getsockname(lfd, (struct sockaddr *)&a, &len);
      sprintf(port, "%d", ntohs(a.sin_port));
      listen(lfd, 1);
      pid_t pid = fork();
      if (pid == 0) {
          int nul = open("/dev/null", O_WRONLY);
          dup2(nul, STDOUT_FILENO);
          alarm(3);
          int cfd = accept(lfd, NULL, NULL);
          if (cfd >= 0) { write(cfd, "pong\n", 5); close(cfd); }
          _exit(0);
      }
      close(lfd);
      return 0;
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #define _GNU_SOURCE
  #include "harness.h"
  #include <stdio.h>

  int main(void) {
      char port[6];
      if (start_pong_server(port) < 0) return 1;
      /* TODO: resolve 127.0.0.1:port, connect, read the reply,
         and print "server said: <reply>" */
      return 0;
  }
  C
checks:
  - name: the client prints the server's reply
    run: cy-run /home/learner/lab/sockets/client
    expect: "server said: pong"
solution: |
  cd /home/learner/lab/sockets/client
  cat > main.c <<'C'
  #define _GNU_SOURCE
  #include "harness.h"
  #include <stdio.h>
  #include <unistd.h>
  #include <sys/socket.h>
  #include <netdb.h>
  #include <sys/wait.h>

  int main(void) {
      char port[6];
      if (start_pong_server(port) < 0) return 1;

      struct addrinfo hints = {0}, *res;
      hints.ai_family = AF_INET;
      hints.ai_socktype = SOCK_STREAM;
      if (getaddrinfo("127.0.0.1", port, &hints, &res) != 0) return 1;

      int fd = socket(res->ai_family, res->ai_socktype, res->ai_protocol);
      connect(fd, res->ai_addr, res->ai_addrlen);
      freeaddrinfo(res);

      char buf[64];
      ssize_t n = read(fd, buf, sizeof buf - 1);
      buf[n] = '\0';
      printf("server said: %s", buf);
      close(fd);
      wait(NULL);
      return 0;
  }
  C
  cy-build .
```

````mistakes
The first failure you meet is a server that is not there. `connect` returns -1 and
sets `errno`, and ignoring that gives you a `read` on a socket that was never
connected:

```console
$ ./client
connect: Connection refused
```

That message is `perror("connect")` printing `errno` after `connect` failed, which is
what you should do with every socket call's return value. `ECONNREFUSED` means the
address resolved and the host answered, but nothing was listening on that port.

The other beginner trap is treating `getaddrinfo`'s failure like a system call's.
It is not: on a name it cannot resolve it returns an `EAI_` code, and reading `errno`
instead tells you nothing useful.

```console
$ ./lookup no.such.host.invalid
getaddrinfo: Name or service not known
```

That line is `gai_strerror(rc)`, not `perror`. Keep the two error channels straight:
`gai_strerror` for `getaddrinfo`, `perror` for `socket`, `connect`, `read` and
`write`.
````
