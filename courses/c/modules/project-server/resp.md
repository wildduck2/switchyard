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
    note: "The client you are building a server for, and the same binary that grades these lessons."
---

Over the next ten lessons you build a server that the real Redis client talks to. It is not a toy
that prints to the screen. It is a program that opens a TCP socket, speaks the wire protocol that
`redis-cli` and `redis-benchmark` speak, and serves the core Redis data types from memory. This
course covers the server, and the Redis course covers Redis itself. Everything you learned in the
systems modules shows up here, sockets, epoll, the heap, a hash table and `fork`. This first
lesson is the smallest end-to-end slice that works against the real client. It parses one
command, writes one reply, and answers `PING`.

## The protocol on the wire

Redis speaks *RESP*, the REdis Serialization Protocol. A client sends a command as a RESP array
of *bulk strings*, a count of elements, then each element as a length-prefixed byte string.
`SET color blue` arrives as these exact bytes, with `\r\n`, carriage return and line feed,
written *CRLF*, ending every part:

```text
*3\r\n        three elements follow
$3\r\nSET\r\n  a 3-byte bulk string: SET
$5\r\ncolor\r\n a 5-byte bulk string: color
$4\r\nblue\r\n  a 4-byte bulk string: blue
```

The lengths are the point. A bulk string carries its byte count up front, `$5`, so the parser
never guesses where a value ends and never needs an escape character. A value may contain spaces,
CRLF, even a NUL, and the `$5` still says exactly five bytes. That is why Redis values are
*binary-safe*. Replies use the same shapes with a one-byte type tag, `+` for a simple string such
as `+OK\r\n`, `-` for an error such as `-ERR ...\r\n`, `:` for an integer such as `:42\r\n`, `$`
for a bulk string, and `*` for an array. Answering `PING` is one simple string, `+PONG\r\n`.

A command is the parsed result of one frame. In C that is an array of byte strings, each with its
own length, because a bulk string is not a C string. It may hold an embedded NUL. The project
header, `server.h`, declares it:

```c
typedef struct {
    char  **argv;   /* argc owned, NUL-terminated byte strings */
    size_t *argl;   /* the length of each, not counting the NUL */
    int     argc;
} command;
```

## Parsing one frame

The parser reads from the front of a buffer and must give one of three answers, because bytes
arrive from a socket in whatever chunks the network hands over. It returns the number of bytes it
consumed on a complete frame, `0` when the frame is incomplete and the rest has not arrived yet,
and `-1` when the bytes are malformed. That three-way return is the whole contract between the
parser and the event loop in the next lesson.

The parser reads `*` and the element count, then for each element reads `$`, its length, that
many body bytes, and the trailing CRLF. The one rule that keeps it safe is to check every read
against `len` before touching the bytes. The element loop in the finished `resp.c`:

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

The length prefix is input from the client, and the client may be wrong or hostile. `$5` is a
claim that five more bytes are coming, and the check `(size_t)j + (size_t)blen + 2 > len` is
where you refuse to believe it until the bytes are actually in the buffer. Skip that check and
the reads after it run past the end of the buffer, which is the bug the Mistakes box shows.

Writing replies is the easy direction. Append the tag, the payload, and CRLF to an output buffer,
as `reply_simple` in `resp.c` does:

```c
void reply_simple(buffer *b, const char *s) {   /* +PONG\r\n */
    buf_append(b, "+", 1);
    buf_append(b, s, strlen(s));
    buf_append(b, "\r\n", 2);
}
```

## A first server, one client at a time

The event loop comes next lesson. For now the server is deliberately simple. It accepts one
connection, reads until a whole frame is present, answers it, and loops. That is enough to talk to
the real client. The task's second check tests the parser directly, with a test it feeds to
`cy-test`, and the third drives the whole program with `redis-cli`. With the task finished and
the server built with `cy-build .`, start it in the background and the real client gets a real
`PONG`:

```console
$ ./prog 7701 &
[1] 80483
listening on 127.0.0.1:7701
$ redis-cli -p 7701 ping
PONG
$ redis-cli -p 7701 echo "hello from redis-cli"
"hello from redis-cli"
$ kill %1
[1]  + 80483 terminated  ./prog 7701
```

`[1] 80483` is zsh reporting the background job and its process ID, and `listening on` is the
server's own first line. That `PONG` travelled as `+PONG\r\n` over a TCP socket to a separate
process that knows nothing about your code except that it speaks RESP. The quotes around the echo
come from `redis-cli`, which marks a bulk string that way when it writes to a terminal. Pipe its
output, as the task's check does, and it prints the bare bytes. `kill %1` stops the job, and zsh
reports that it ended. The server is real from the first lesson.

```quiz
id: resp-three-returns
question: "A client's bytes so far are `*2\\r\\n$3\\r\\nGET\\r\\n$5\\r\\ncol` (the 5-byte value is cut off). What should `resp_parse` return?"
options:
  - text: "0, meaning the frame is incomplete, so wait for more bytes and parse again from the same place."
    correct: true
    why: "The value claims 5 bytes but only 3 are present, so the frame is not yet whole, and 0 tells the loop to keep the bytes and retry."
  - text: "-1, because the value is shorter than its length prefix says."
    why: "A short value is not malformed, only incomplete, and the missing bytes arrive in a later read. -1 is for bytes that can never be a valid frame."
  - text: "The number of bytes present, parsing the value as `col`."
    why: "That would hand back a 3-byte value where the client promised 5. The parser must wait for all five."
  - text: "2, the element count."
    why: "The return value is bytes consumed from the buffer, not the array count, and nothing is consumed until the frame is complete."
explain: "Bytes arrive in arbitrary chunks. A parser over a stream must tell three cases apart. A complete frame is consumed and its length returned, an incomplete one returns 0 and keeps the bytes, and a malformed one returns -1."
```

```quiz
id: resp-binary-safe
question: "Why can a Redis bulk string hold a value that contains `\\r\\n` or a NUL byte, when a plain text protocol could not?"
options:
  - text: "Because the value is length-prefixed (`$5`), so the parser copies exactly that many bytes and never scans for a delimiter."
    correct: true
    why: "The byte count is known before the body is read, so no byte inside the body is special."
  - text: "Because RESP escapes `\\r\\n` and NUL with a backslash."
    why: "RESP has no escaping. It relies entirely on the length prefix, which is why values are binary-safe."
  - text: "Because C strings can contain NUL bytes."
    why: "A C string ends at the first NUL, which is exactly why the parser stores an explicit length alongside each value."
  - text: "Because the value is sent as base64."
    why: "RESP sends raw bytes, not base64, and the length prefix is what makes raw bytes safe."
explain: "A length-prefixed field needs no delimiter and no escape character, so every byte in the body is data. The parser stores `argl[i]` next to `argv[i]` because the body is bytes, not a C string."
```

```task
id: build-resp-parser
title: Parse RESP and answer PING
goal: |
  In `~/lab/project-server/server`, the server is scaffolded. `main.c` is a working blocking
  server and the reply writers in `resp.c` are written, but `resp_parse` is a stub that returns
  `-1`. Implement `resp_parse` so it turns one RESP frame at the front of `buf` into `*cmd`:

  - accept an array frame, `*N\r\n` then `N` bulk strings `$len\r\n...\r\n`
  - return the bytes consumed on a complete frame, `0` if it is incomplete, `-1` if malformed
  - check every length against `len` before reading the bytes, and free a half-built command on
    the incomplete path so a partial frame leaks nothing

  `resp.c` already has two helpers. `parse_len` reads a length and its CRLF, and `parse_inline`
  parses a bare line like `PING`, the inline form `redis-cli` can also send. Call `parse_inline`
  when the first byte is not `*`. The hidden tests parse frames directly, and the last check
  drives your server with the real `redis-cli`.
hints:
  - "A bulk string body plus its CRLF needs `j + blen + 2 <= len` bytes present before you copy it."
  - "On the incomplete path, `free` each `argv[a]` you already allocated, then return 0."
  - "`redis-cli ping` sends `*1\\r\\n$4\\r\\nPING\\r\\n`, and your reply is `+PONG\\r\\n` through `reply_simple`."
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
The length prefix is the first thing an attacker, or a bug, lies about. Delete the bounds check,
line 124 of the finished `resp.c`, and the parser trusts every `$` length without checking it
against the bytes actually present. The task's second check stops on it:

```console
==80192==ERROR: AddressSanitizer: global-buffer-overflow on address 0xaaaae044d0f6 at pc 0xaaaae0449430 bp 0xffffed6c23e0 sp 0xffffed6c23d0
SUMMARY: AddressSanitizer: global-buffer-overflow resp.c:125 in resp_parse
```

The test that trips it is the incomplete frame from the quiz, 20 bytes that end in `$5\r\ncol`.
The body starts at byte 17 and claims five bytes, so line 125, the CRLF check after the body,
reads byte 22 of a string literal that has 21, counting its NUL. The overflow is "global" because
a string literal lives in static storage, not on the heap. That read comes before the `memcpy`,
which would copy from past the end too. The fix is the bounds check.
`(size_t)j + (size_t)blen + 2 > len` means the body and its CRLF are not all here, so return `0`
and wait. A parser over a network stream treats every length as a claim to be
verified against the buffer, never as a fact. The same discipline is what the next lesson's event
loop relies on when it feeds you bytes a handful at a time.
````
