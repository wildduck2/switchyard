---
id: resp
title: "The RESP protocol"
summary: "Parse and write RESP2, the line protocol redis-cli speaks, and answer PING from the real client against a first blocking server."
minutes: 22
objectives:
  - "Read a RESP2 array-of-bulk-strings frame byte by byte and turn it into a command"
  - "Return the right thing for a complete frame, an incomplete one, and a malformed one"
  - "Write RESP replies and answer PING and ECHO from the real redis-cli"
sources:
  - title: "Redis serialization protocol (RESP) specification"
    url: https://redis.io/docs/latest/develop/reference/protocol-spec/
  - title: "cppreference: memcpy"
    url: https://en.cppreference.com/w/c/string/byte/memcpy
  - title: "accept(2)"
    url: https://man7.org/linux/man-pages/man2/accept.2.html
resources:
  - title: "redis-cli reference"
    url: https://redis.io/docs/latest/develop/tools/cli/
    kind: reference
    note: "The client you are building a server for; the same binary that grades these lessons."
---

Over the next ten lessons you build a server that the real Redis client talks to. Not a toy that
prints to the screen: a program that opens a TCP socket, speaks the wire protocol `redis-cli` and
`redis-benchmark` speak, and serves the core Redis data types from memory. This course owns the
server; the Redis course owns Redis itself. Everything you learned in the systems modules shows up
here: sockets, epoll, the heap, a hash table, `fork`. This first lesson is the smallest end-to-end
slice that works against the real client: parse one command, write one reply, answer `PING`.

## The protocol on the wire

Redis speaks **RESP** (REdis Serialization Protocol). A client sends a command as a **RESP array of
bulk strings**: a count of elements, then each element as a length-prefixed byte string. `SET color
blue` arrives as these exact bytes, with `\r\n` (carriage return, line feed, written **CRLF**)
ending every part:

```text
*3\r\n        three elements follow
$3\r\nSET\r\n  a 3-byte bulk string: SET
$5\r\ncolor\r\n a 5-byte bulk string: color
$4\r\nblue\r\n  a 4-byte bulk string: blue
```

The lengths are the point. A **bulk string** carries its byte count up front (`$5`), so the parser
never guesses where a value ends and never needs an escape character: a value may contain spaces,
CRLF, even a NUL, and the `$5` still says exactly five bytes. That is why Redis values are
*binary-safe*. Replies use the same shapes with a one-byte type tag: `+` a simple string
(`+OK\r\n`), `-` an error (`-ERR ...\r\n`), `:` an integer (`:42\r\n`), `$` a bulk string, and `*`
an array. Answering `PING` is one simple string: `+PONG\r\n`.

A command is the parsed result of one frame. In C that is an array of byte strings, each with its
own length, because a bulk string is not a C string: it may hold an embedded NUL. The project
header declares it:

```c
typedef struct {
    char  **argv;   /* argc owned, NUL-terminated byte strings */
    size_t *argl;   /* the length of each, not counting the NUL */
    int     argc;
} command;
```

## Parsing one frame

The parser reads from the front of a buffer and must answer one of three things, because bytes
arrive from a socket in whatever chunks the network hands over. It returns the number of bytes it
**consumed** on a complete frame, `0` when the frame is **incomplete** (the rest has not arrived
yet, come back with more), and `-1` when the bytes are **malformed**. That three-way return is the
whole contract between the parser and the event loop in the next lesson.

The shape is: read `*`, read the element count, then for each element read `$`, its length, that
many body bytes, and the trailing CRLF. The one rule that keeps it safe is to check every read
against `len` *before* touching the bytes:

```c
for (long a = 0; a < argc; a++) {
    if ((size_t)i >= len || buf[i] != '$') goto incomplete_or_bad;
    long blen = 0;
    long j = parse_len(buf, len, (size_t)i + 1, &blen);
    if (j == 0) goto incomplete;
    if (j < 0 || blen < 0) goto bad;
    if ((size_t)j + (size_t)blen + 2 > len) goto incomplete;   /* body + CRLF not all here */
    if (buf[j + blen] != '\r' || buf[j + blen + 1] != '\n') goto bad;
    char *w = malloc((size_t)blen + 1);
    memcpy(w, buf + j, (size_t)blen);
    w[blen] = '\0';
    argv[a] = w;
    argl[a] = (size_t)blen;
    i = j + blen + 2;
}
```

The length prefix is attacker-controlled input, not a fact. `$5` is a *claim* that five more bytes
are coming; the check `(size_t)j + blen + 2 > len` is where you refuse to believe it until the
bytes are actually in the buffer. Skip that check and the `memcpy` reads past the end of the
buffer, which is the bug the sanitizer catches at the end of this lesson.

Writing replies is the easy direction: append the tag, the payload, and CRLF to an output buffer.

```c
void reply_simple(buffer *b, const char *s) {   /* +PONG\r\n */
    buf_append(b, "+", 1);
    buf_append(b, s, strlen(s));
    buf_append(b, "\r\n", 2);
}
```

## A first server, one client at a time

The event loop comes next lesson. For now the server is deliberately simple: accept one connection,
read until a whole frame is present, answer it, loop. It is enough to talk to the real client. The
unit tests check the parser directly; `redis-cli` checks the whole program. Here the parser passes
its tests, and the real client gets a real `PONG`:

```console
$ cy-test .
ok
$ ./prog 7701 &
$ redis-cli -p 7701 ping
PONG
$ redis-cli -p 7701 echo "hello from redis-cli"
hello from redis-cli
```

That `PONG` travelled as `+PONG\r\n` over a TCP socket to a separate process that knows nothing
about your code except that it speaks RESP. The server is real from the first lesson.

```quiz
id: resp-three-returns
question: "A client's bytes so far are `*2\\r\\n$3\\r\\nGET\\r\\n$5\\r\\ncol` (the 5-byte value is cut off). What should `resp_parse` return?"
options:
  - text: "0, meaning the frame is incomplete: wait for more bytes, then parse again from the same place."
    correct: true
    why: "The value claims 5 bytes but only 3 are present, so the frame is not yet whole; 0 tells the loop to keep the bytes and retry."
  - text: "-1, because the value is shorter than its length prefix says."
    why: "A short value is not malformed, only incomplete; the missing bytes arrive in a later read. -1 is for bytes that can never be a valid frame."
  - text: "The number of bytes present, parsing the value as `col`."
    why: "That would hand back a 3-byte value where the client promised 5; the parser must wait for all five."
  - text: "2, the element count."
    why: "The return value is bytes consumed from the buffer, not the array count, and nothing is consumed until the frame is complete."
explain: "Bytes arrive in arbitrary chunks. A parser over a stream must distinguish complete (consume and return the count), incomplete (return 0, keep the bytes), and malformed (return -1)."
```

```quiz
id: resp-binary-safe
question: "Why can a Redis bulk string hold a value that contains `\\r\\n` or a NUL byte, when a plain text protocol could not?"
options:
  - text: "Because the value is length-prefixed (`$5`), so the parser copies exactly that many bytes and never scans for a delimiter."
    correct: true
    why: "The byte count is known before the body is read, so no byte inside the body is special."
  - text: "Because RESP escapes `\\r\\n` and NUL with a backslash."
    why: "RESP has no escaping; it relies entirely on the length prefix, which is why values are binary-safe."
  - text: "Because C strings can contain NUL bytes."
    why: "A C string ends at the first NUL; that is exactly why the parser stores an explicit length alongside each value."
  - text: "Because the value is sent as base64."
    why: "RESP sends raw bytes, not base64; the length prefix is what makes raw bytes safe."
explain: "A length-prefixed field needs no delimiter and no escape character, so every byte in the body is data. The parser stores `argl[i]` next to `argv[i]` because the body is bytes, not a C string."
```

```task
id: build-resp-parser
title: Parse RESP and answer PING
goal: |
  In `~/lab/project-server/server`, the server is scaffolded: `main.c` is a working blocking
  server, the reply writers in `resp.c` are written, but `resp_parse` is a stub that returns `-1`.
  Implement `resp_parse` so it turns one RESP frame at the front of `buf` into `*cmd`:

  - accept an array frame (`*N\r\n` then `N` bulk strings `$len\r\n...\r\n`);
  - return the bytes consumed on a complete frame, `0` if it is incomplete, `-1` if malformed;
  - check every length against `len` before reading the bytes, and free a half-built command on
    the incomplete path so a partial frame leaks nothing.

  A simple inline fallback (a bare line like `PING`) is already handled for you. The hidden tests
  parse frames directly; the check then drives your server with the real `redis-cli`.
hints:
  - "A bulk string body plus its CRLF needs `j + blen + 2 <= len` bytes present before you copy it."
  - "On the incomplete path, `free` each `argv[a]` you already allocated, then return 0."
  - "`redis-cli ping` sends `*1\\r\\n$4\\r\\nPING\\r\\n`; your reply is `+PONG\\r\\n` via `reply_simple`."
folder: /home/learner/lab/project-server/server
setup: |
  @include shared/resp.sh
  prepare_resp
checks:
  - name: the server builds clean
    run: cy-build /home/learner/lab/project-server/server
    expect: ok
  - name: the parser handles complete, incomplete and inline frames
    run: |
      cy-test /home/learner/lab/project-server/server <<'T'
      #include <cy/assert.h>
      #include "server.h"
      #include <string.h>
      CY_TEST(array_frame) {
          const char *f = "*3\r\n$3\r\nSET\r\n$5\r\ncolor\r\n$4\r\nblue\r\n";
          command c; long used = resp_parse(f, strlen(f), &c);
          CY_ASSERT_EQ(used, (long)strlen(f));
          CY_ASSERT_EQ(c.argc, 3);
          CY_ASSERT_STR(c.argv[0], "SET");
          CY_ASSERT_STR(c.argv[1], "color");
          CY_ASSERT_STR(c.argv[2], "blue");
          command_free(&c);
      }
      CY_TEST(incomplete_frame) {
          const char *f = "*2\r\n$3\r\nGET\r\n$5\r\ncol";
          command c;
          CY_ASSERT_EQ(resp_parse(f, strlen(f), &c), 0L);
      }
      CY_TEST(inline_frame) {
          const char *f = "PING\r\n";
          command c; resp_parse(f, strlen(f), &c);
          CY_ASSERT_EQ(c.argc, 1);
          CY_ASSERT_STR(c.argv[0], "PING");
          command_free(&c);
      }
      T
    expect: ok
  - name: the real redis-cli gets a reply
    run: |
      D=/home/learner/lab/project-server/server
      cy-build "$D" >/dev/null 2>&1
      "$D/prog" 7701 >/dev/null 2>&1 &
      p=$!
      i=0; while [ $i -lt 30 ]; do redis-cli -p 7701 ping 2>/dev/null | grep -q PONG && break; i=$((i+1)); sleep 0.1; done
      redis-cli -p 7701 ping
      redis-cli -p 7701 echo "hello from redis-cli"
      kill $p 2>/dev/null
    expect: |
      PONG
      hello from redis-cli
solution: |
  @include shared/resp.sh
  solve_resp
  cd /home/learner/lab/project-server/server && cy-build .
```

````mistakes
The length prefix is the first thing an attacker, or a bug, lies about. Trust `$100` without
checking it against the bytes actually present, and the `memcpy` walks off the end of the buffer.
Under the sanitizer the read is caught the instant it happens, with the file and line:

```console
$ cy-test .
==59640==ERROR: AddressSanitizer: global-buffer-overflow on address 0x559e9ac9e26c ...
SUMMARY: AddressSanitizer: global-buffer-overflow resp.c:12 in resp_parse
```

The fix is the bounds check: `(size_t)j + blen + 2 > len` means the body and its CRLF are not all
here, so return `0` and wait. A parser over a network stream treats every length as a claim to be
verified against the buffer, never as a fact. The same discipline is what the next lesson's event
loop relies on when it feeds you bytes a handful at a time.
````
