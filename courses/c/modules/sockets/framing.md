---
id: framing
title: Partial reads and framing
summary: "A stream has no message boundaries, and read and write can move fewer bytes than you asked, so loop until done and frame each message with a length prefix."
minutes: 18
objectives:
  - Loop over short reads and writes until the whole buffer has moved
  - Explain why a stream socket has no message boundaries
  - Frame a message with a length prefix and read it back whole
sources:
  - title: "read(2) manual page"
    url: https://man7.org/linux/man-pages/man2/read.2.html
  - title: "send(2) manual page"
    url: https://man7.org/linux/man-pages/man2/send.2.html
  - title: "Beej's Guide to Network Programming: handling partial sends"
    url: https://beej.us/guide/bgnet/html/split/slightly-advanced-techniques.html
resources:
  - title: "write(2) manual page"
    url: https://man7.org/linux/man-pages/man2/write.2.html
    kind: reference
    note: "The return value you must respect: the count of bytes actually written."
---

A TCP connection is a **byte stream**: an ordered run of bytes with no marks in it.
You wrote `"welcome\n"` in the last lesson and the client read `"welcome\n"`, and it is
tempting to conclude that one `write` becomes one `read`. It does not. The stream
carries bytes, not messages, and a single `read` may return a slice of what was
written, or the tail of one message glued to the head of the next. This lesson is
about the two habits that make a stream usable: looping over short transfers, and
putting your own boundaries back with a length prefix.

## read returns a count, not a message

`read` and `write` return how many bytes they moved, and that number can be smaller
than you asked for. To see it, have the sender write a line in two pieces with a pause
between, and let the reader call `read` once:

```c
write(sv[1], "GET ", 4);                 // first half of the message
nanosleep(&(struct timespec){.tv_nsec = 50000000}, NULL);
write(sv[1], "/index.html\n", 12);       // second half, 50 ms later
```

```console
$ ./short
asked for up to 255 bytes, one read returned 4: GET
```

One `read`, asking for up to 255 bytes, returned 4. The other 12 bytes had not arrived
yet, so the reader got what was there and no more. This is normal and it is not an
error: a **short read** (a `read` returning fewer bytes than the buffer holds) means
"here is what is available right now." Treating that 4-byte result as the whole message
is the bug; the kernel did exactly what it promised. `write` has the matching behavior:
a **short write** returns fewer than you asked when the kernel's send buffer is nearly
full, and the rest is your job to send.

## Loop until the whole buffer moves

The fix is a loop that advances a pointer by the returned count until nothing is left.
Write every byte:

```c
int write_full(int fd, const void *buf, size_t len) {
    const char *p = buf;
    while (len > 0) {
        ssize_t n = write(fd, p, len);
        if (n < 0) return -1;            // a real error
        p += n; len -= (size_t)n;        // advance by what was written
    }
    return 0;
}
```

And read an exact count, stopping if the peer closes early:

```c
int read_full(int fd, void *buf, size_t len) {
    char *p = buf;
    while (len > 0) {
        ssize_t n = read(fd, p, len);
        if (n < 0) return -1;            // error
        if (n == 0) return 0;            // EOF before len bytes: peer closed
        p += n; len -= (size_t)n;
    }
    return 1;                            // got all len bytes
}
```

Both move a pointer `p` forward and shrink the remaining `len` by the count each call
returned. `read_full` has a third case the writer does not: `read` returning `0` means
end of stream, the peer closed, and there is no more to wait for. A program that reads
a fixed-size header must use a loop like this, because the header can arrive in pieces.

## Frame a message with a length prefix

Looping solves "move exactly N bytes," but on a stream you often do not know N: the
sender knows how long its message is, the receiver does not. So the sender says. The
simplest framing is a **length prefix**: write the length as a fixed-size integer,
then the bytes. The receiver reads the fixed-size length first, then reads exactly
that many bytes.

```c
int send_frame(int fd, const void *buf, uint32_t len) {
    uint32_t net = htonl(len);           // length in network byte order
    if (write_full(fd, &net, 4) < 0) return -1;
    return write_full(fd, buf, len);
}

long recv_frame(int fd, void *buf, uint32_t cap) {
    uint32_t net;
    if (read_full(fd, &net, 4) != 1) return -1;   // read the 4-byte length
    uint32_t len = ntohl(net);
    if (len > cap) return -1;            // refuse a frame larger than our buffer
    if (read_full(fd, buf, len) != 1) return -1;
    return (long)len;
}
```

```console
$ ./demo
got 15 bytes: GET /index.html
```

The length goes out as four bytes with `htonl`, so a big-endian and a little-endian
machine agree on the order; the byte-order lesson later in this module is entirely
about that `htonl`. The receiver reads those four bytes with `read_full`, converts them
back with `ntohl`, and only then reads the payload. The `len > cap` check is not
optional: the length came off the wire, so a hostile or buggy peer could claim four
billion bytes, and without the check you would try to read into a buffer that small.
Every length you read from a stream is untrusted until you have bounded it.

```quiz
id: short-read-meaning
question: "You call `read(fd, buf, 255)` on a connected TCP socket and it returns 4. What does that mean?"
options:
  - text: "Four bytes were available now; more may arrive, so you must loop to get the rest."
    correct: true
    why: "A short read returns what is currently available; the rest of the message can come on later reads."
  - text: "The message was exactly 4 bytes long and is complete."
    why: "The stream has no boundaries; a 4-byte return does not mean the message is 4 bytes, only that 4 bytes were ready."
  - text: "An error occurred; 4 is a partial-failure code."
    why: "A positive return is a success reporting a count; errors are -1. Four bytes were delivered."
  - text: "The connection closed after 4 bytes."
    why: "A return of 0 signals EOF; a return of 4 means 4 bytes were read and the connection is still open."
explain: "`read` returns the count available right now, which can be less than you asked. Loop, advancing by the returned count, until you have the bytes you need."
```

```quiz
id: frame-cap-trace
question: "`recv_frame` reads a 4-byte length off the wire, converts it with `ntohl`, and the value is 4000000000 while `cap` is 64. What should happen?"
options:
  - text: "Return an error without reading the payload, because the claimed length exceeds the buffer."
    correct: true
    why: "The length is attacker-controlled; the `len > cap` check rejects it before any read into the 64-byte buffer."
  - text: "Read 4000000000 bytes into `buf`, since the sender said that is the length."
    why: "That overflows the 64-byte buffer. A length read from the wire must be bounded before it is used."
  - text: "Read only 64 bytes and discard the rest silently."
    why: "Silently truncating corrupts the stream: the leftover bytes become the next frame's header. Reject it instead."
  - text: "It cannot happen; `ntohl` caps the value at the buffer size."
    why: "`ntohl` only reorders bytes; it does no bounds checking. The explicit `len > cap` test is what protects you."
explain: "A length taken from the stream is untrusted. Check `len > cap` and refuse an oversized frame before reading, or you invite a buffer overflow driven by the peer."
```

## Frame it yourself

```task
id: length-prefix-framing
title: Send and receive a length-prefixed frame
goal: |
  In `~/lab/sockets/framing`, `frame.c` already has `write_full` and `read_full`.
  Write the two framing functions declared in `frame.h`:

  - `send_frame(fd, buf, len)`: write the 4-byte length in network order, then the
    payload. Return 0 on success, -1 on error.
  - `recv_frame(fd, buf, cap)`: read the 4-byte length, convert it, reject a frame
    larger than `cap`, then read exactly that many bytes. Return the length, or -1.

  Use `write_full` and `read_full`, and `htonl`/`ntohl` for the length. The tests
  send a frame through a `socketpair` and read it back.
hints:
  - "`htonl(len)` into a `uint32_t`, then `write_full(fd, &net, 4)`, then `write_full(fd, buf, len)`."
  - "Read 4 bytes with `read_full`, `ntohl` them, and return -1 if the length is greater than `cap`."
  - "`read_full` returns 1 for a full read, 0 for EOF, -1 for error; treat anything but 1 as a failure."
folder: /home/learner/lab/sockets/framing
setup: |
  mkdir -p /home/learner/lab/sockets/framing
  cd /home/learner/lab/sockets/framing
  [ -f frame.h ] || cat > frame.h <<'H'
  #ifndef FRAME_H
  #define FRAME_H
  #include <stddef.h>
  #include <stdint.h>
  /* Write every byte of buf; return 0 on success, -1 on error. */
  int write_full(int fd, const void *buf, size_t len);
  /* Read exactly len bytes; return 1 on success, 0 on EOF before len, -1 on error. */
  int read_full(int fd, void *buf, size_t len);
  /* Send a 4-byte big-endian length, then len payload bytes. Return 0 or -1. */
  int send_frame(int fd, const void *buf, uint32_t len);
  /* Read one frame into buf (at most cap bytes). Return its length, or -1. */
  long recv_frame(int fd, void *buf, uint32_t cap);
  #endif
  H
  [ -f frame.c ] || cat > frame.c <<'C'
  #define _GNU_SOURCE
  #include "frame.h"
  #include <unistd.h>
  #include <arpa/inet.h>

  int write_full(int fd, const void *buf, size_t len) {
      const char *p = buf;
      while (len > 0) {
          ssize_t n = write(fd, p, len);
          if (n < 0) return -1;
          p += n; len -= (size_t)n;
      }
      return 0;
  }
  int read_full(int fd, void *buf, size_t len) {
      char *p = buf;
      while (len > 0) {
          ssize_t n = read(fd, p, len);
          if (n < 0) return -1;
          if (n == 0) return 0;
          p += n; len -= (size_t)n;
      }
      return 1;
  }
  long recv_frame(int fd, void *buf, uint32_t cap) {
      (void)fd; (void)buf; (void)cap;
      return -1;   /* TODO: read the length, bound it, read the payload */
  }
  int send_frame(int fd, const void *buf, uint32_t len) {
      (void)fd; (void)buf; (void)len;
      return -1;   /* TODO: write the length prefix, then the payload */
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include "frame.h"
  int main(void) { printf("framing\n"); return 0; }
  C
checks:
  - name: frames round-trip, empty frames work, oversized frames are rejected
    run: |
      cy-test /home/learner/lab/sockets/framing <<'T'
      #define _GNU_SOURCE
      #include <cy/assert.h>
      #include <string.h>
      #include <sys/socket.h>
      #include <arpa/inet.h>
      #include "frame.h"
      CY_TEST(roundtrip) {
          int sv[2];
          CY_ASSERT(socketpair(AF_UNIX, SOCK_STREAM, 0, sv) == 0);
          const char *msg = "Content-Length: 12";
          CY_ASSERT_EQ(send_frame(sv[0], msg, (uint32_t)strlen(msg)), 0);
          char buf[64] = {0};
          long n = recv_frame(sv[1], buf, sizeof buf);
          CY_ASSERT_EQ(n, (long)strlen(msg));
          CY_ASSERT_STR(buf, msg);
      }
      CY_TEST(empty_frame) {
          int sv[2];
          socketpair(AF_UNIX, SOCK_STREAM, 0, sv);
          CY_ASSERT_EQ(send_frame(sv[0], "", 0), 0);
          char buf[8] = {0};
          CY_ASSERT_EQ(recv_frame(sv[1], buf, sizeof buf), 0);
      }
      CY_TEST(reject_oversize) {
          int sv[2];
          socketpair(AF_UNIX, SOCK_STREAM, 0, sv);
          uint32_t big = htonl(1000000);
          write_full(sv[0], &big, 4);
          char buf[64];
          CY_ASSERT_EQ(recv_frame(sv[1], buf, sizeof buf), -1);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/sockets/framing
  cat > frame.c <<'C'
  #define _GNU_SOURCE
  #include "frame.h"
  #include <unistd.h>
  #include <arpa/inet.h>

  int write_full(int fd, const void *buf, size_t len) {
      const char *p = buf;
      while (len > 0) {
          ssize_t n = write(fd, p, len);
          if (n < 0) return -1;
          p += n; len -= (size_t)n;
      }
      return 0;
  }
  int read_full(int fd, void *buf, size_t len) {
      char *p = buf;
      while (len > 0) {
          ssize_t n = read(fd, p, len);
          if (n < 0) return -1;
          if (n == 0) return 0;
          p += n; len -= (size_t)n;
      }
      return 1;
  }
  int send_frame(int fd, const void *buf, uint32_t len) {
      uint32_t net = htonl(len);
      if (write_full(fd, &net, 4) < 0) return -1;
      return write_full(fd, buf, len);
  }
  long recv_frame(int fd, void *buf, uint32_t cap) {
      uint32_t net;
      if (read_full(fd, &net, 4) != 1) return -1;
      uint32_t len = ntohl(net);
      if (len > cap) return -1;
      if (read_full(fd, buf, len) != 1) return -1;
      return (long)len;
  }
  C
  cy-build .
```

````mistakes
The classic framing bug is a single `read` that assumes it got the whole message:

```c
char buf[256];
ssize_t n = read(fd, buf, sizeof buf);   // might be a slice, might be two messages
process(buf, n);
```

On loopback with tiny messages this looks fine for weeks, then fails under load or
across a real network, because the stream delivers bytes when it has them. A message
can arrive split across two reads, or two messages can land in one read. The length
prefix plus `read_full` is the fix: read a fixed-size length, then read exactly that
many bytes, so each `recv_frame` returns one whole message no matter how the bytes were
chopped on the way.
````
