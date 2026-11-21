---
id: ipv6-and-byte-order
title: IPv6 and byte order
summary: "Convert integers to network byte order with htons and htonl, and write one program that works over IPv4 and IPv6 by resolving through getaddrinfo."
minutes: 17
objectives:
  - Convert ports and lengths to and from network byte order
  - Serialize a big-endian integer by hand and read it back
  - Write address-family-independent code with getaddrinfo and sockaddr_storage
sources:
  - title: "byteorder(3) manual page"
    url: https://man7.org/linux/man-pages/man3/byteorder.3.html
  - title: "ipv6(7) manual page"
    url: https://man7.org/linux/man-pages/man7/ipv6.7.html
  - title: "inet_ntop(3) manual page"
    url: https://man7.org/linux/man-pages/man3/inet_ntop.3.html
resources:
  - title: "Beej's Guide to Network Programming: IP addresses, structs, and data munging"
    url: https://beej.us/guide/bgnet/html/split/ip-addresses-structs-and-data-munging.html
    kind: guide
    note: Byte order, the address structs, and converting between text and binary.
---

Two machines on a network may disagree about how a number is laid out in memory. An x86-64
or Arm64 machine stores the 16-bit value `443` as the byte `0xBB` then `0x01`, lowest byte
first, and that is *little-endian*. A network protocol cannot leave this to chance, so it
fixes one order, *big-endian*, highest byte first, and calls it *network byte order*. Every
multi-byte integer that crosses a socket, such as a port or a length prefix, must be
converted. This lesson is about doing that conversion, and about writing one program that
does not care whether it is talking IPv4 or IPv6.

## htons and htonl

The conversion functions are named for what they do. `htons` is host-to-network-short, for
16 bits, `htonl` is host-to-network-long, for 32 bits, and `ntohs` and `ntohl` go the other
way. On a little-endian machine they swap the bytes, and on a big-endian one they do nothing.
You call them without caring which, and the code is correct either way. `bo.c` prints the
bytes in memory before and after:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <stdint.h>
#include <arpa/inet.h>

int main(void) {
    uint16_t port = 443;
    uint8_t *raw = (uint8_t *)&port;
    uint16_t net = htons(port);
    uint8_t *b = (uint8_t *)&net;
    printf("host 443 = 0x%04x\n", port);
    printf("bytes in memory without htons: %02x %02x\n", raw[0], raw[1]);
    printf("network order bytes: %02x %02x\n", b[0], b[1]);

    uint32_t host = 0x01020304;
    uint32_t n32 = htonl(host);
    uint8_t *c = (uint8_t *)&n32;
    printf("host 0x%08x -> network bytes: %02x %02x %02x %02x\n",
           host, c[0], c[1], c[2], c[3]);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra bo.c -o bo
$ ./bo
host 443 = 0x01bb
bytes in memory without htons: bb 01
network order bytes: 01 bb
host 0x01020304 -> network bytes: 01 02 03 04
```

Look at the bytes. The value `443` is `0x01bb`. Stored as it is, on this little-endian
machine, its bytes are `bb 01`, low byte first. After `htons` they are `01 bb`, the high byte
first, which is network order. The 32-bit case is the same idea, and `0x01020304` becomes the
bytes `01 02 03 04`, most significant first. This is the conversion the framing lesson's
length prefix relied on, and it is why a port goes into a `sockaddr` through `htons`.

## Big-endian by hand

`htons` and `htonl` are convenient, but doing the conversion by hand makes it clear what
"big-endian" means. To serialize a 32-bit value into four bytes, highest first, you shift and
mask:

```c
void put_u32be(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24);      // most significant byte first
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;              // least significant last
}
uint32_t get_u32be(const uint8_t *p) {
    return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 |
           (uint32_t)p[2] << 8 | p[3];
}
```

This code gives the same bytes as `htonl` on every machine, because it never touches the
integer's in-memory layout. It works in terms of value, a shift by 24 for the top byte,
instead of address. That is the robust way to write a wire format, and it is what the task
asks you to do.

## One program, IPv4 or IPv6

*IPv6* uses 128-bit addresses, written as groups of hex digits. `::1` is its loopback, the
counterpart of IPv4's `127.0.0.1`. The reason to resolve through `getaddrinfo` is that you
never hard-code which family you speak. Ask for `AF_UNSPEC` and it returns whatever the name
has. `af.c` prints each address with `inet_ntop`:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <sys/socket.h>
#include <netdb.h>
#include <netinet/in.h>
#include <arpa/inet.h>

int main(void) {
    struct addrinfo hints = {0}, *res, *p;
    hints.ai_family = AF_UNSPEC;            // IPv4 or IPv6, whatever resolves
    hints.ai_socktype = SOCK_STREAM;
    int rc = getaddrinfo("localhost", "443", &hints, &res);
    if (rc != 0) { fprintf(stderr, "getaddrinfo: %s\n", gai_strerror(rc)); return 1; }
    for (p = res; p; p = p->ai_next) {
        char host[NI_MAXHOST];
        void *addr = p->ai_family == AF_INET
            ? (void *)&((struct sockaddr_in *)p->ai_addr)->sin_addr
            : (void *)&((struct sockaddr_in6 *)p->ai_addr)->sin6_addr;
        inet_ntop(p->ai_family, addr, host, sizeof host);   // address to text
        printf("%s %s\n", p->ai_family == AF_INET ? "IPv4" : "IPv6", host);
    }
    freeaddrinfo(res);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra af.c -o af
$ ./af
IPv6 ::1
IPv4 127.0.0.1
```

`localhost` resolved to both families. A client would hand each entry to the same `socket`
and `connect` calls, passing `p->ai_family`, `p->ai_addr` and `p->ai_addrlen` straight
through, and never branch on the family. Only the printing has to look inside, because the
binary address sits in a different field of each family's struct. `inet_ntop` turns that
binary address back into text, and its partner `inet_pton` parses text into binary. When you
must store an address whose family you do not know yet, use `struct sockaddr_storage`, a type
large enough to hold any address family, and pass its size to `recvfrom` or `accept`. Code
written this way needs no change on the day the host gets an IPv6 address.

```quiz
id: htons-needed
question: "You set `addr.sin_port = 443;` directly, with no `htons`, on a little-endian machine. What port does the socket use?"
options:
  - text: "47873, because the bytes of 443 are interpreted in the wrong order."
    correct: true
    why: "The socket reads sin_port as network order, and the raw little-endian bytes of 443 read big-endian are 0xBB01, which is 47873."
  - text: "443, because the kernel converts the port for you."
    why: "The kernel expects sin_port already in network order and does no conversion, so the wrong bytes stand."
  - text: "0, because an unconverted port is rejected."
    why: "It is not rejected. It is silently misread as a different port number."
  - text: "A compile error, because `sin_port` requires `htons`."
    why: "Nothing in the type system enforces the conversion, so it compiles and silently uses the wrong port."
explain: "`sin_port` must hold network byte order. Assigning 443 directly leaves little-endian bytes that the socket reads big-endian as 47873. Always wrap a port in `htons`."
```

```quiz
id: put-u32be-trace
question: "What are the four bytes written by `put_u32be(b, 0x0A0B0C0D)`, in order `b[0]` to `b[3]`?"
options:
  - text: "0x0A 0x0B 0x0C 0x0D"
    correct: true
    why: "Big-endian stores the most significant byte first, so v>>24 is 0x0A, down to v&0xFF, which is 0x0D."
  - text: "0x0D 0x0C 0x0B 0x0A"
    why: "That is little-endian, least significant first, and put_u32be writes most significant first."
  - text: "0x0D 0x0A 0x0B 0x0C"
    why: "No rotation happens, and the bytes come out strictly most to least significant."
  - text: "It depends on the machine's endianness."
    why: "The shift-and-mask code works on values, not memory layout, so it gives the same bytes everywhere."
explain: "`put_u32be` writes `v>>24`, `v>>16`, `v>>8` and `v`, each masked to a byte, so the bytes are `0x0A 0x0B 0x0C 0x0D`, most significant first, on any machine."
```

## Serialize a wire format

```task
id: network-order-codec
title: Put integers on the wire in network order
goal: |
  In `~/lab/sockets/netorder`, finish the four functions in `netorder.c`, declared in
  `netorder.h`, that store and load big-endian integers:

  - `put_u16be` and `get_u16be` for a 16-bit value, such as a port.
  - `put_u32be` and `get_u32be` for a 32-bit value, such as a length.

  Write each by hand with shifts and masks, most significant byte first, so the result
  is the same on any machine. Do not call `htons` or `htonl`. Build with `cy-build .`.
hints:
  - "For `put_u16be`, write `p[0] = v >> 8; p[1] = v;`, casting each to `uint8_t`."
  - "For `get_u16be`, return `(uint16_t)p[0] << 8 | p[1]`."
  - "For 32 bits, shift by 24, 16, 8 and 0, and cast the shifted operands to `uint32_t`, because a byte is promoted to `int`, and shifting a byte of 0x80 or more left by 24 overflows it."
folder: /home/learner/lab/sockets/netorder
setup: |
  mkdir -p /home/learner/lab/sockets/netorder
  cd /home/learner/lab/sockets/netorder
  [ -f netorder.h ] || cat > netorder.h <<'H'
  #ifndef NETORDER_H
  #define NETORDER_H
  #include <stdint.h>
  /* Store v as 2 big-endian (network-order) bytes at p. */
  void put_u16be(uint8_t *p, uint16_t v);
  /* Read 2 big-endian bytes at p back into a uint16_t. */
  uint16_t get_u16be(const uint8_t *p);
  /* Store v as 4 big-endian bytes at p. */
  void put_u32be(uint8_t *p, uint32_t v);
  /* Read 4 big-endian bytes at p back into a uint32_t. */
  uint32_t get_u32be(const uint8_t *p);
  #endif
  H
  [ -f netorder.c ] || cat > netorder.c <<'C'
  #include "netorder.h"

  void put_u16be(uint8_t *p, uint16_t v) {
      (void)p; (void)v;   /* TODO: p[0] is the high byte, p[1] the low */
  }
  uint16_t get_u16be(const uint8_t *p) {
      (void)p;
      return 0;           /* TODO */
  }
  void put_u32be(uint8_t *p, uint32_t v) {
      (void)p; (void)v;   /* TODO: high byte first */
  }
  uint32_t get_u32be(const uint8_t *p) {
      (void)p;
      return 0;           /* TODO */
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include "netorder.h"
  int main(void) { printf("netorder\n"); return 0; }
  C
checks:
  - name: integers serialize to the right bytes and round-trip
    run: |
      cy-test /home/learner/lab/sockets/netorder <<'T'
      #include <cy/assert.h>
      #include "netorder.h"
      CY_TEST(u16_port) {
          uint8_t b[2];
          put_u16be(b, 443);
          CY_ASSERT_EQ(b[0], 0x01);
          CY_ASSERT_EQ(b[1], 0xBB);
          CY_ASSERT_EQ(get_u16be(b), 443);
      }
      CY_TEST(u32_length) {
          uint8_t b[4];
          put_u32be(b, 0x01020304u);
          CY_ASSERT_EQ(b[0], 1);
          CY_ASSERT_EQ(b[1], 2);
          CY_ASSERT_EQ(b[2], 3);
          CY_ASSERT_EQ(b[3], 4);
          CY_ASSERT_EQ(get_u32be(b), 0x01020304u);
      }
      CY_TEST(u32_roundtrip_high_bit) {
          uint8_t b[4];
          put_u32be(b, 0xDEADBEEFu);
          CY_ASSERT_EQ(get_u32be(b), 0xDEADBEEFu);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/sockets/netorder
  cat > netorder.c <<'C'
  #include "netorder.h"

  void put_u16be(uint8_t *p, uint16_t v) {
      p[0] = (uint8_t)(v >> 8);
      p[1] = (uint8_t)v;
  }
  uint16_t get_u16be(const uint8_t *p) {
      return (uint16_t)((uint16_t)p[0] << 8 | p[1]);
  }
  void put_u32be(uint8_t *p, uint32_t v) {
      p[0] = (uint8_t)(v >> 24);
      p[1] = (uint8_t)(v >> 16);
      p[2] = (uint8_t)(v >> 8);
      p[3] = (uint8_t)v;
  }
  uint32_t get_u32be(const uint8_t *p) {
      return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 |
             (uint32_t)p[2] << 8 | p[3];
  }
  C
  cy-build .
```

````mistakes
The bug that hides for months is a port set without `htons`. `forgot.c` makes it, binds the
socket, and then asks the kernel with `getsockname` which port it really got:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>

int main(void) {
    int s = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in addr = {0};
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = 443;                        // wrong: no htons
    if (bind(s, (struct sockaddr *)&addr, sizeof addr) < 0) { perror("bind"); return 1; }

    struct sockaddr_in got;
    socklen_t len = sizeof got;
    getsockname(s, (struct sockaddr *)&got, &len);   // ask the kernel what it bound
    printf("meant port 443, the socket is bound to port %u\n", ntohs(got.sin_port));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra forgot.c -o forgot
$ ./forgot
meant port 443, the socket is bound to port 47873
```

Nothing warns you. `sin_port` is a plain 16-bit integer, so `addr.sin_port = 443;` compiles,
and on a little-endian machine the kernel reads those bytes in the other order, as `0xBB01`,
port 47873. The connection then fails or reaches the wrong service, with no hint why. Wrap
every port in `htons` going in and `ntohs` coming out, and keep the same discipline for any
length or count you put on the wire.
````
