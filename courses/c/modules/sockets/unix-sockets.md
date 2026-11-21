---
id: unix-sockets
title: Unix domain sockets
summary: "Connect processes on one machine through a socket in the filesystem, and pass an open file descriptor from one process to another with SCM_RIGHTS."
minutes: 18
objectives:
  - Bind and connect a Unix-domain socket on a filesystem path
  - Remove a stale socket file before binding
  - Pass an open file descriptor over a socket with an SCM_RIGHTS control message
sources:
  - title: "unix(7) manual page"
    url: https://man7.org/linux/man-pages/man7/unix.7.html
  - title: "cmsg(3) manual page"
    url: https://man7.org/linux/man-pages/man3/cmsg.3.html
  - title: "sendmsg(2) manual page"
    url: https://man7.org/linux/man-pages/man2/sendmsg.2.html
resources:
  - title: "recvmsg(2) manual page"
    url: https://man7.org/linux/man-pages/man2/recvmsg.2.html
    kind: reference
    note: The receive side of ancillary data, including how SCM_RIGHTS arrives.
---

Not every connection crosses a network. Two processes on the same machine, a web server and
its database, a daemon and its control tool, often talk through a *Unix domain socket*, a
socket named by a path in the filesystem instead of an IP address and port. The calls are the
ones you already know, `socket`, `bind`, `listen`, `accept` and `connect`, with a different
address family and address type. In return you get lower overhead than loopback TCP,
filesystem permissions as access control, and one thing no network socket can do, handing a
live file descriptor to another process.

## A socket in the filesystem

The address is a `struct sockaddr_un` holding a path, and the family is `AF_UNIX`. This is
the server, `userver.c`:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <sys/socket.h>
#include <sys/un.h>

int main(void) {
    const char *path = "/tmp/greet.sock";
    unlink(path);                         // remove any stale socket file
    int lfd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (lfd < 0) { perror("socket"); return 1; }
    struct sockaddr_un a = {0};
    a.sun_family = AF_UNIX;
    strcpy(a.sun_path, path);             // the path is the address
    if (bind(lfd, (struct sockaddr *)&a, sizeof a) < 0) { perror("bind"); return 1; }
    if (listen(lfd, 1) < 0) { perror("listen"); return 1; }
    int cfd = accept(lfd, NULL, NULL);
    if (cfd < 0) { perror("accept"); return 1; }
    write(cfd, "over a unix socket\n", 19);
    close(cfd);
    close(lfd);
    unlink(path);                         // clean up on the way out
    return 0;
}
```

The client, `uclient.c`, is the same shape, with `connect` in place of `bind`, `listen` and
`accept`:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <sys/socket.h>
#include <sys/un.h>

int main(void) {
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) { perror("socket"); return 1; }
    struct sockaddr_un a = {0};
    a.sun_family = AF_UNIX;
    strcpy(a.sun_path, "/tmp/greet.sock");
    if (connect(fd, (struct sockaddr *)&a, sizeof a) < 0) { perror("connect"); return 1; }

    char buf[64];
    ssize_t n = read(fd, buf, sizeof buf - 1);
    if (n < 0) { perror("read"); return 1; }
    buf[n] = '\0';
    printf("client read: %s", buf);
    close(fd);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra userver.c -o userver
$ gcc -std=c23 -Wall -Wextra uclient.c -o uclient
$ (./userver &) ; sleep 0.2; ./uclient
client read: over a unix socket
$ ls -l /tmp/greet.sock
ls: cannot access '/tmp/greet.sock': No such file or directory
```

The server removed its socket file on the way out, so `ls` finds nothing.

The only differences from the TCP server are the family, `AF_UNIX`, the address type,
`struct sockaddr_un`, whose `sun_path` is a filesystem path, and the `unlink`. There is no
`getaddrinfo`, no byte order and no port, because the path is the address. `bind` creates a
special file at that path, which is why the server `unlink`s it before binding and again when
done.

## The stale socket file

That `unlink` before `bind` is not decoration. `bind` creates the socket file, and it does
not disappear when the process dies, so a server that crashed leaves the file behind.
`ustale.c` is `userver.c` without the first `unlink`. Start it, kill it with `SIGKILL` while
it waits in `accept`, so it never reaches its cleanup, and start it again:

```console
$ gcc -std=c23 -Wall -Wextra ustale.c -o ustale
$ (./ustale &) ; sleep 0.2; pkill -KILL -x ustale
$ ls -l /tmp/greet.sock
srwxrwxr-x 1 learner learner 0 Nov 21 17:39 /tmp/greet.sock
$ ./ustale
bind: Address already in use
```

The `s` at the start of the mode is the file type, a socket. The path already exists as a
socket file from the killed run, and `bind` will not overwrite it. `userver`, which unlinks
first, starts cleanly over the same leftover file:

```console
$ (./userver &) ; sleep 0.2; ./uclient
client read: over a unix socket
```

Removing the path first with `unlink`, which fails harmlessly when the file is missing and
removes it when it is there, makes the server safe to restart. This is the Unix-socket
version of the TCP lesson's `SO_REUSEADDR`, a small step that turns a confusing restart
failure into a clean start.

## Passing a descriptor

A Unix socket can do one thing no other socket can. A file descriptor is an index into a
per-process table, so descriptor 5 in one process is unrelated to descriptor 5 in another.
But over a Unix socket you can send the descriptor itself. The kernel duplicates the
underlying open file into the receiving process and gives it a fresh number. This is how a
listener process can hand a connected socket to a worker, or a privileged process can open a
file and pass it to an unprivileged one.

The descriptor rides in a *control message*, also called ancillary data, separate from the
normal data bytes, built with the `cmsg` macros and sent with `sendmsg`. The control
message's type is `SCM_RIGHTS`, which means "these bytes are descriptors".

```c
int send_fd(int sock, int fd) {
    char dummy = 'x';                         // at least one data byte must go too
    struct iovec iov = { .iov_base = &dummy, .iov_len = 1 };
    char cbuf[CMSG_SPACE(sizeof(int))] = {0}; // room for one descriptor
    struct msghdr msg = {0};
    msg.msg_iov = &iov;
    msg.msg_iovlen = 1;
    msg.msg_control = cbuf;
    msg.msg_controllen = sizeof cbuf;
    struct cmsghdr *c = CMSG_FIRSTHDR(&msg);
    c->cmsg_level = SOL_SOCKET;
    c->cmsg_type = SCM_RIGHTS;                 // "this carries descriptors"
    c->cmsg_len = CMSG_LEN(sizeof(int));
    memcpy(CMSG_DATA(c), &fd, sizeof(int));    // the descriptor to send
    return sendmsg(sock, &msg, 0) < 0 ? -1 : 0;
}
```

The receiver mirrors it with `recvmsg`, reads the control message, and copies out a
descriptor that is valid in its own table. `passfd.c` puts `send_fd` together with that
`recv_fd` and a `main` that forks first. Only the parent opens the message file, after the
fork, so the child has no way to the file except the descriptor that arrives over the socket
pair:

```c
#define _GNU_SOURCE
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <sys/socket.h>
#include <sys/wait.h>

int send_fd(int sock, int fd) {
    char dummy = 'x';                         // at least one data byte must go too
    struct iovec iov = { .iov_base = &dummy, .iov_len = 1 };
    char cbuf[CMSG_SPACE(sizeof(int))] = {0}; // room for one descriptor
    struct msghdr msg = {0};
    msg.msg_iov = &iov;
    msg.msg_iovlen = 1;
    msg.msg_control = cbuf;
    msg.msg_controllen = sizeof cbuf;
    struct cmsghdr *c = CMSG_FIRSTHDR(&msg);
    c->cmsg_level = SOL_SOCKET;
    c->cmsg_type = SCM_RIGHTS;                 // "this carries descriptors"
    c->cmsg_len = CMSG_LEN(sizeof(int));
    memcpy(CMSG_DATA(c), &fd, sizeof(int));    // the descriptor to send
    return sendmsg(sock, &msg, 0) < 0 ? -1 : 0;
}

int recv_fd(int sock) {
    char dummy;
    struct iovec iov = { .iov_base = &dummy, .iov_len = 1 };
    char cbuf[CMSG_SPACE(sizeof(int))] = {0};
    struct msghdr msg = {0};
    msg.msg_iov = &iov;
    msg.msg_iovlen = 1;
    msg.msg_control = cbuf;
    msg.msg_controllen = sizeof cbuf;
    if (recvmsg(sock, &msg, 0) < 0) return -1;
    struct cmsghdr *c = CMSG_FIRSTHDR(&msg);
    if (!c || c->cmsg_type != SCM_RIGHTS) return -1;
    int fd;
    memcpy(&fd, CMSG_DATA(c), sizeof(int));    // a descriptor number valid here
    return fd;
}

int main(void) {
    int sv[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, sv) < 0) { perror("socketpair"); return 1; }

    if (fork() == 0) {                         // the child never opens the file
        close(sv[0]);
        int fd = recv_fd(sv[1]);
        if (fd < 0) { fprintf(stderr, "recv_fd failed\n"); return 1; }
        char buf[128];
        ssize_t n = read(fd, buf, sizeof buf - 1);
        if (n < 0) { perror("read"); return 1; }
        buf[n] = '\0';
        printf("child got descriptor %d\n", fd);
        printf("read through the passed fd: %s", buf);
        return 0;
    }
    close(sv[1]);
    int fd = open("message.txt", O_RDONLY);    // only the parent opens it, after the fork
    if (fd < 0) { perror("open message.txt"); return 1; }
    printf("parent opened message.txt as descriptor %d\n", fd);
    fflush(stdout);
    if (send_fd(sv[0], fd) < 0) { perror("sendmsg"); return 1; }
    close(fd);
    wait(NULL);
    return 0;
}
```

```console
$ printf 'passed through a unix socket\n' > message.txt
$ gcc -std=c23 -Wall -Wextra passfd.c -o passfd
$ ./passfd
parent opened message.txt as descriptor 4
child got descriptor 3
read through the passed fd: passed through a unix socket
```

The parent opened the file as descriptor 4, and it arrived in the child as descriptor 3, the
lowest number free in the child's table after it closed `sv[0]`. The child never opened the
file, yet it read the contents through a descriptor that came over the socket. The `cmsg`
macros, `CMSG_SPACE`, `CMSG_FIRSTHDR`, `CMSG_LEN` and `CMSG_DATA`, handle the alignment and
sizing the control buffer needs, which is why you never compute those offsets by hand. One
data byte, `dummy`, goes along because Linux delivers no control message on a stream socket
without at least one byte of real data to carry it. `nodata.c` is `passfd.c` with both
`.iov_len = 1` changed to 0:

```console
$ gcc -std=c23 -Wall -Wextra nodata.c -o nodata
$ timeout 5 ./nodata
parent opened message.txt as descriptor 4
$ echo "exit $?"
exit 124
```

`sendmsg` with zero data bytes sent nothing at all, descriptor included, so the child waited
in `recvmsg` until `timeout` killed the program.

```quiz
id: unix-address
question: "What plays the role of the address for an `AF_UNIX` socket, and what must the server do that a TCP server does not?"
options:
  - text: "A filesystem path in `sun_path`, and the server must `unlink` a stale socket file before `bind`."
    correct: true
    why: "A Unix socket is named by a path, and bind leaves a socket file behind that must be removed before rebinding."
  - text: "An IP address and port, and the server must call `htons` on the port."
    why: "That is a TCP socket. A Unix socket uses a path and has no port or byte order."
  - text: "A path, but `bind` overwrites any existing file, so no cleanup is needed."
    why: "bind does not overwrite an existing socket file. It fails with EADDRINUSE, so you unlink first."
  - text: "A numeric socket ID the kernel assigns, which the server prints for the client."
    why: "The kernel assigns nothing here. The address is the path the server chooses."
explain: "An `AF_UNIX` address is a filesystem path in `sun_path`. `bind` creates a socket file there and will not overwrite one, so the server `unlink`s any stale file before binding."
```

```quiz
id: scm-rights-trace
question: "Process A opens a file as descriptor 5 and sends it to process B with `SCM_RIGHTS`. In B, `recv_fd` returns 7. What is descriptor 7 in B?"
options:
  - text: "A valid descriptor for the same open file, so B can read it even though B never opened the file."
    correct: true
    why: "SCM_RIGHTS duplicates the underlying open file into B's table at a new number, and it refers to the same file."
  - text: "The number 5, since descriptor numbers are shared between processes."
    why: "Descriptor numbers are per-process, and the kernel assigns a fresh number in B, here 7."
  - text: "Invalid, because a descriptor cannot be used outside the process that opened it."
    why: "That is true of sending the raw number, but SCM_RIGHTS transfers the open file itself, giving B a working descriptor."
  - text: "A copy of the file's bytes."
    why: "No bytes are copied. A reference to the open file is installed in B's descriptor table."
explain: "`SCM_RIGHTS` duplicates the open file into the receiver's table under a new number. Descriptor 7 in B refers to the same open file as descriptor 5 in A, so B can read it without opening the file itself."
```

## Pass a descriptor yourself

```task
id: pass-a-descriptor
title: Send an open descriptor over a Unix socket
goal: |
  In `~/lab/sockets/unix`, `harness.c` provides `recv_fd(sock)`, the receive side.
  Write `send_fd(sock, fd)` in `passfd.c`, declared in `passfd.h`, so it sends one open
  descriptor across a Unix-domain socket in an `SCM_RIGHTS` control message. `main.c`
  opens `message.txt`, makes a `socketpair`, sends the file's descriptor with your
  `send_fd`, receives it with `recv_fd`, and reads the file through the received
  descriptor, printing exactly:

  ```
  read through the passed fd: passed through a unix socket
  ```

  Build with `cy-build .`.
hints:
  - "Build a `struct msghdr` with a one-byte `iovec` and a `msg_control` buffer of `CMSG_SPACE(sizeof(int))`."
  - "Fill the first `cmsghdr` with `cmsg_level = SOL_SOCKET`, `cmsg_type = SCM_RIGHTS` and `cmsg_len = CMSG_LEN(sizeof(int))`, then `memcpy` the fd into `CMSG_DATA(c)`."
  - "Send it all with one `sendmsg`, and return -1 if `sendmsg` fails."
folder: /home/learner/lab/sockets/unix
setup: |
  mkdir -p /home/learner/lab/sockets/unix
  cd /home/learner/lab/sockets/unix
  [ -f message.txt ] || printf 'passed through a unix socket\n' > message.txt
  [ -f passfd.h ] || cat > passfd.h <<'H'
  #ifndef PASSFD_H
  #define PASSFD_H
  /* Send one open descriptor fd across the Unix-domain socket sock using an
     SCM_RIGHTS control message. Return 0 on success, -1 on error. */
  int send_fd(int sock, int fd);
  /* Receive one descriptor from sock (sent with send_fd). Return the new
     descriptor, or -1 on error. */
  int recv_fd(int sock);
  #endif
  H
  [ -f harness.c ] || cat > harness.c <<'C'
  #define _GNU_SOURCE
  #include "passfd.h"
  #include <string.h>
  #include <sys/socket.h>

  int recv_fd(int sock) {
      char dummy;
      struct iovec iov = { .iov_base = &dummy, .iov_len = 1 };
      char cbuf[CMSG_SPACE(sizeof(int))] = {0};
      struct msghdr msg = {0};
      msg.msg_iov = &iov;
      msg.msg_iovlen = 1;
      msg.msg_control = cbuf;
      msg.msg_controllen = sizeof cbuf;
      if (recvmsg(sock, &msg, 0) < 0) return -1;
      struct cmsghdr *c = CMSG_FIRSTHDR(&msg);
      if (!c || c->cmsg_type != SCM_RIGHTS) return -1;
      int fd;
      memcpy(&fd, CMSG_DATA(c), sizeof(int));
      return fd;
  }
  C
  [ -f passfd.c ] || cat > passfd.c <<'C'
  #define _GNU_SOURCE
  #include "passfd.h"
  #include <string.h>
  #include <sys/socket.h>

  int send_fd(int sock, int fd) {
      (void)sock; (void)fd;
      /* TODO: build a msghdr with a one-byte iovec and an SCM_RIGHTS control
         message carrying fd, then sendmsg it. */
      return -1;
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #define _GNU_SOURCE
  #include "passfd.h"
  #include <stdio.h>
  #include <unistd.h>
  #include <fcntl.h>
  #include <sys/socket.h>

  int main(void) {
      int sv[2];
      if (socketpair(AF_UNIX, SOCK_STREAM, 0, sv) < 0) return 1;
      int fd = open("message.txt", O_RDONLY);
      if (fd < 0) return 1;
      if (send_fd(sv[0], fd) < 0) return 1;
      int got = recv_fd(sv[1]);
      if (got < 0) return 1;
      char buf[64];
      ssize_t n = read(got, buf, sizeof buf - 1);
      if (n < 0) return 1;
      buf[n] = '\0';
      printf("read through the passed fd: %s", buf);
      return 0;
  }
  C
checks:
  - name: the file is read through the passed descriptor
    run: cy-run /home/learner/lab/sockets/unix
    expect: "read through the passed fd: passed through a unix socket"
solution: |
  cd /home/learner/lab/sockets/unix
  cat > passfd.c <<'C'
  #define _GNU_SOURCE
  #include "passfd.h"
  #include <string.h>
  #include <sys/socket.h>

  int send_fd(int sock, int fd) {
      char dummy = 'x';
      struct iovec iov = { .iov_base = &dummy, .iov_len = 1 };
      char cbuf[CMSG_SPACE(sizeof(int))] = {0};
      struct msghdr msg = {0};
      msg.msg_iov = &iov;
      msg.msg_iovlen = 1;
      msg.msg_control = cbuf;
      msg.msg_controllen = sizeof cbuf;
      struct cmsghdr *c = CMSG_FIRSTHDR(&msg);
      c->cmsg_level = SOL_SOCKET;
      c->cmsg_type = SCM_RIGHTS;
      c->cmsg_len = CMSG_LEN(sizeof(int));
      memcpy(CMSG_DATA(c), &fd, sizeof(int));
      return sendmsg(sock, &msg, 0) < 0 ? -1 : 0;
  }
  C
  cy-build .
```

````mistakes
The restart failure returns here in its Unix-socket form when you forget to `unlink`, as
`ustale.c` did above:

```console
$ ./ustale
bind: Address already in use
```

The socket file from the last run is still on disk, and `bind` will not reuse it.
`unlink(path)` before `bind` clears it, and it is harmless when the file is already gone.

The other common slip is sending a descriptor with plain `write` instead of a control
message. Writing the integer `5` sends the number 5, which is meaningless in the other
process, where descriptor 5 is something else entirely, or nothing at all. Only an
`SCM_RIGHTS` control message, sent with `sendmsg`, transfers the open file so the receiver
gets a working descriptor.
````
