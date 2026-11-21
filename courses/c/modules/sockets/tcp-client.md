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

A network connection is a file descriptor you can `read` and `write`, the same `int` that
[[files-and-descriptors]] covered. What is new is how you get one. You do not `open` a path.
You name a machine and a service, let the system turn that name into an address, make a
*socket*, an endpoint for communication created by the `socket` call, and `connect` it. This
lesson writes the client half of that, a program that reaches a server on the loopback
address and reads one line back.

## The socket API is POSIX, not ISO C

The functions in this module come from POSIX, not the C standard, so a strict C23 build
hides them. `nomacro.c` calls `getaddrinfo` with nothing else in front of its includes:

```c
#include <stdio.h>
#include <sys/socket.h>
#include <netdb.h>

int main(void) {
    struct addrinfo hints = {0}, *res;
    int rc = getaddrinfo("127.0.0.1", "9000", &hints, &res);
    printf("getaddrinfo returned %d\n", rc);
    return 0;
}
```

The compiler cannot even see the types:

```console
$ gcc -std=c23 -Wall -Wextra nomacro.c -o x
nomacro.c: In function 'main':
nomacro.c:6:12: error: variable 'hints' has initializer but incomplete type
    6 |     struct addrinfo hints = {0}, *res;
      |            ^~~~~~~~
nomacro.c:6:30: warning: excess elements in struct initializer
    6 |     struct addrinfo hints = {0}, *res;
      |                              ^
nomacro.c:6:30: note: (near initialization for 'hints')
nomacro.c:6:21: error: storage size of 'hints' isn't known
    6 |     struct addrinfo hints = {0}, *res;
      |                     ^~~~~
nomacro.c:7:14: error: implicit declaration of function 'getaddrinfo' [-Wimplicit-function-declaration]
    7 |     int rc = getaddrinfo("127.0.0.1", "9000", &hints, &res);
      |              ^~~~~~~~~~~
nomacro.c:6:21: warning: unused variable 'hints' [-Wunused-variable]
    6 |     struct addrinfo hints = {0}, *res;
      |                     ^~~~~
```

Every line comes from two causes. `struct addrinfo` is unknown, so GCC cannot size or
initialize `hints`, and `getaddrinfo` was never declared. The warnings are fallout from the
first error. Clang names the same two problems differently, which is worth seeing once so you
recognise either:

```console
$ clang -std=c23 -Wall -Wextra nomacro.c -o x
nomacro.c:6:21: error: variable has incomplete type 'struct addrinfo'
    6 |     struct addrinfo hints = {0}, *res;
      |                     ^
nomacro.c:6:12: note: forward declaration of 'struct addrinfo'
    6 |     struct addrinfo hints = {0}, *res;
      |            ^
nomacro.c:7:14: error: use of undeclared identifier 'getaddrinfo'
    7 |     int rc = getaddrinfo("127.0.0.1", "9000", &hints, &res);
      |              ^~~~~~~~~~~
2 errors generated.
```

The fix is a *feature-test macro*, a `#define` before any `#include` that tells the headers
which non-standard interfaces to expose. `_GNU_SOURCE` turns on everything glibc offers,
which includes the whole socket API, so put it on the first line of every file in this
module:

```c
#define _GNU_SOURCE
#include <sys/socket.h>
#include <netdb.h>
```

## getaddrinfo turns a name into addresses

You could fill in an address structure by hand, but then your code only speaks one address
family and you handle byte order yourself. `getaddrinfo`, the name-to-address resolver, does
both for you. You describe what you want in a `struct addrinfo` of hints, and it hands back a
linked list of ready-to-use addresses. This is `client.c`:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <unistd.h>
#include <sys/socket.h>
#include <netdb.h>

int main(void) {
    struct addrinfo hints = {0}, *res;
    hints.ai_family = AF_INET;          // IPv4, where AF_UNSPEC would allow either
    hints.ai_socktype = SOCK_STREAM;    // TCP, a byte stream

    int rc = getaddrinfo("127.0.0.1", "9000", &hints, &res);
    if (rc != 0) {
        fprintf(stderr, "getaddrinfo: %s\n", gai_strerror(rc));
        return 1;
    }

    int fd = socket(res->ai_family, res->ai_socktype, res->ai_protocol);
    if (fd < 0) { perror("socket"); return 1; }
    if (connect(fd, res->ai_addr, res->ai_addrlen) < 0) { perror("connect"); return 1; }
    freeaddrinfo(res);                  // the list is heap-allocated, so free it

    char buf[256];
    ssize_t n = read(fd, buf, sizeof buf - 1);
    if (n < 0) { perror("read"); return 1; }
    buf[n] = '\0';
    printf("client got: %s", buf);
    close(fd);
    return 0;
}
```

The client needs something listening on port 9000. The next lesson writes that server in C.
For now `nc`, netcat, plays it. `nc -l 127.0.0.1 9000` listens on that address and port and
sends whatever arrives on its standard input to the first client. The parentheses run it in
the background of a subshell, `sleep 0.2` gives it time to start listening, and then the
client runs:

```console
$ gcc -std=c23 -Wall -Wextra client.c -o client
$ (printf 'hello from the server\n' | nc -l 127.0.0.1 9000 &) ; sleep 0.2; ./client
client got: hello from the server
```

Read it top to bottom. `getaddrinfo` takes the host, `"127.0.0.1"`, the service, `"9000"`,
which is a port number or a name like `"http"`, the hints, and the address of a
`struct addrinfo *` it fills in. It returns `0` on success or a non-zero error code, which is
not an `errno`, so you turn it into text with `gai_strerror`, not `perror`. On success `res`
points at the first address. `socket` makes an endpoint of the family, type and protocol that
address wants, and `connect` points it at the server. Both return -1 and set `errno` on
failure, so those two are checked with `perror`. Then it is an ordinary descriptor, read with
`read` and released with `close`.

`freeaddrinfo` matters. The list `getaddrinfo` returns is allocated on the heap, so it is
yours to release, exactly like memory from `malloc`. Leak it in a long-running program and
you have the slow leak that [[memory-and-lifetimes]] warned about.

## Try every address, not just the first

`getaddrinfo` returns a list because a name can map to several addresses, and only some may
work. `lookup.c` resolves any name you give it, asking for either family with `AF_UNSPEC`,
and prints every entry, using `getnameinfo` with `NI_NUMERICHOST` to turn each address back
into text:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <sys/socket.h>
#include <netdb.h>

int main(int argc, char **argv) {
    if (argc != 2) { fprintf(stderr, "usage: %s HOST\n", argv[0]); return 2; }

    struct addrinfo hints = {0}, *res;
    hints.ai_family = AF_UNSPEC;        // IPv4 or IPv6, whatever the name has
    hints.ai_socktype = SOCK_STREAM;

    int rc = getaddrinfo(argv[1], "80", &hints, &res);
    if (rc != 0) {
        fprintf(stderr, "getaddrinfo: %s\n", gai_strerror(rc));
        return 1;
    }
    for (struct addrinfo *p = res; p != NULL; p = p->ai_next) {
        char host[NI_MAXHOST];
        getnameinfo(p->ai_addr, p->ai_addrlen, host, sizeof host, NULL, 0, NI_NUMERICHOST);
        printf("%s %s\n", p->ai_family == AF_INET6 ? "IPv6" : "IPv4", host);
    }
    freeaddrinfo(res);
    return 0;
}
```

`localhost` has two addresses, one per family:

```console
$ gcc -std=c23 -Wall -Wextra lookup.c -o lookup
$ ./lookup localhost
IPv6 ::1
IPv4 127.0.0.1
```

A server might listen on only one of them. So the robust client walks the list and keeps the
first socket that connects, with a loop like this in place of the single `socket` and
`connect`:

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
`ai_addrlen`, so you pass the entry's own fields to `socket` and `connect` and never mix
them. This same loop, unchanged, connects over IPv4 or IPv6 once you set `ai_family` to
`AF_UNSPEC`, and that is the reason to resolve through `getaddrinfo` instead of building an
address yourself. The byte-order lesson later in this module returns to why that independence
is worth having.

```quiz
id: gai-return
question: "`getaddrinfo` returns a non-zero value. How do you turn it into a message?"
options:
  - text: "`gai_strerror(rc)`, because its return code is not an errno."
    correct: true
    why: "getaddrinfo reports resolver errors through its own return value, and gai_strerror maps those codes to text."
  - text: "`perror(\"getaddrinfo\")`, which prints the current errno."
    why: "The return value is not an errno, so perror would print an unrelated message from whatever last set errno."
  - text: "`strerror(rc)`, the same table perror uses."
    why: "strerror maps errno values, not getaddrinfo's EAI_* codes, so use gai_strerror."
  - text: "Check `errno` directly against `EAI_NONAME`."
    why: "The EAI_* codes are returned, not placed in errno. Read the return value and pass it to gai_strerror."
explain: "`getaddrinfo` returns its own error codes, the EAI_* family. Translate them with `gai_strerror`. `errno`, `perror` and `strerror` are for system calls that fail by returning -1."
```

```quiz
id: gai-leak-trace
question: "A client calls `getaddrinfo` in a loop, once per request, and never calls `freeaddrinfo`. What happens over a long run?"
options:
  - text: "It leaks heap memory, a little on every request, because each returned list is never freed."
    correct: true
    why: "getaddrinfo allocates the addrinfo list on the heap, and without freeaddrinfo each call's list leaks."
  - text: "Nothing, because `getaddrinfo` reuses one static buffer with nothing to free."
    why: "The list is heap-allocated per call, not a shared static buffer, so it must be freed."
  - text: "It crashes on the second call because the list from the first is still in use."
    why: "A second call allocates a fresh list, and the leak grows silently without any crash."
  - text: "The addresses go stale and `connect` starts failing."
    why: "Staleness is not the issue. The memory accumulates because it is never released."
explain: "The returned list is heap memory. Pair every successful `getaddrinfo` with a `freeaddrinfo`, or the program leaks a bit of heap on every call."
```

## Write the client

```task
id: connect-and-read
title: Connect to a server and read its reply
goal: |
  In `~/lab/sockets/client`, the file `harness.c` already starts a tiny server for
  you. `start_pong_server(port)` picks a free loopback port, writes it into `port`,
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
The first failure you meet is a server that is not there. Run `client.c` with nothing
listening on port 9000:

```console
$ ./client
connect: Connection refused
$ echo "exit $?"
exit 1
```

That message is `perror("connect")` printing `errno` after `connect` returned -1.
`ECONNREFUSED` means the address resolved and the host answered, but nothing was listening on
that port, so the kernel refused the connection. A client that ignored the return value would
go on to `read` from a socket that was never connected, get -1 back, and then use that -1 as
an index into `buf`.

The other beginner trap is treating `getaddrinfo`'s failure like a system call's. It is not
one. On a name it cannot resolve it returns an `EAI_` code, and reading `errno` instead tells
you nothing useful. `lookup.c` from above shows the right channel:

```console
$ ./lookup no.such.host.invalid
getaddrinfo: Name or service not known
```

That line is `gai_strerror(rc)` for `EAI_NONAME`, not `perror`. Keep the two error channels
straight, `gai_strerror` for `getaddrinfo`, and `perror` for `socket`, `connect`, `read` and
`write`.
````
