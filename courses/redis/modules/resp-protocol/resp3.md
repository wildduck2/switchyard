---
id: resp3
title: RESP3 and HELLO
summary: "Switch a connection to RESP3 with HELLO and read its richer types: null, double, boolean, big number, verbatim string, map, set, attribute and push. HELLO also authenticates and names the connection in one step. Compare each type with what RESP2 sends for the same reply."
minutes: 30
objectives:
  - Switch protocols with `HELLO`, and read its reply
  - Decode every RESP3 type, and its RESP2 equivalent
  - Authenticate and name a connection with `HELLO ... AUTH ... SETNAME`
  - Know what `AUTH` does, and what RESP3 enables
sources:
  - title: "RESP3 in the protocol specification"
    url: https://redis.io/docs/latest/develop/reference/protocol-spec/
  - title: "HELLO"
    url: https://redis.io/docs/latest/commands/hello/
  - title: "AUTH"
    url: https://redis.io/docs/latest/commands/auth/
---

## HELLO

A connection starts in RESP2. `HELLO 3` switches it to RESP3 and replies with facts about the server, itself in RESP3 as a **map**:

```console runnable
$ printf 'HELLO 3\r\n' | nc -N -w 2 localhost 6379 | sed -n l | head -14
%7\r$
$6\r$
server\r$
$5\r$
redis\r$
$7\r$
version\r$
$6\r$
8.10.3\r$
$5\r$
proto\r$
:3\r$
$2\r$
id\r$
```

`%7` is a map of seven pairs: server, version, protocol, connection id, mode, role and the loaded modules. `HELLO 2` switches back, and an unknown version is refused with `-NOPROTO`.

## The types

`DEBUG PROTOCOL type` returns a sample of each type, which makes them easy to see. The `HELLO` reply is long, so an `ECHO ---` marks where the interesting part starts:

```console runnable
$ printf 'HELLO 3\r\nECHO ---\r\nGET nosuch\r\nZADD z 1.5 a\r\nZSCORE z a\r\nDEBUG PROTOCOL true\r\nDEBUG PROTOCOL bignum\r\nDEBUG PROTOCOL verbatim\r\nDEBUG PROTOCOL set\r\nDEBUG PROTOCOL map\r\n' | nc -N -w 2 localhost 6379 | sed -n l | sed -n '/^---\\r\$$/,$p'
---\r$
_\r$
:1\r$
,1.5\r$
#t\r$
(1234567999999999999999999999999999999\r$
=29\r$
txt:This is a verbatim$
string\r$
~3\r$
:0\r$
:1\r$
:2\r$
%3\r$
:0\r$
#f\r$
:1\r$
#t\r$
:2\r$
#f\r$
```

| Byte | Type | RESP2 sends instead |
|---|---|---|
| `_` | null | `$-1` or `*-1` |
| `,` | double, such as a sorted-set score | a bulk string `"1.5"` |
| `#` | boolean, `#t` or `#f` | an integer 1 or 0 |
| `(` | big number, any size | a bulk string |
| `=` | verbatim string: a 3-letter format, `txt` or `mkd`, then text | a bulk string |
| `~` | set, unordered and unique | an array |
| `%` | map, key and value pairs | a flat array |
| `\|` | attribute: extra data attached to the next reply | dropped |
| `>` | push: data the server sends unasked | (pub/sub messages are arrays) |

The same requests in RESP2 show what a client had to guess before:

```console runnable
$ printf 'HELLO 2\r\nECHO ---\r\nZSCORE z a\r\nDEBUG PROTOCOL true\r\nDEBUG PROTOCOL map\r\n' | nc -N -w 2 localhost 6379 | sed -n l | sed -n '/^---\\r\$$/,$p'
---\r$
$3\r$
1.5\r$
:1\r$
*6\r$
:0\r$
:0\r$
:1\r$
:1\r$
:2\r$
:0\r$
```

## Push replies

**Push** is the type that changes how clients work. Pub/sub messages ([[pub-sub]]) and client-side cache invalidations (the client-side caching module) arrive as push replies, marked so a client can tell them from replies to its own commands. That is why a RESP3 connection can subscribe and still run ordinary commands:

```console runnable
$ printf 'HELLO 3\r\nECHO ---\r\nDEBUG PROTOCOL push\r\n' | nc -N -w 2 localhost 6379 | sed -n l | sed -n '/^---\\r\$$/,$p'
---\r$
$40\r$
Some real reply following the push reply\r$
>2\r$
$16\r$
server-cpu-usage\r$
:42\r$
```

The sample sent the command's own reply, a bulk string, and then a push (`>2`, two elements) that arrived unasked. A RESP3 client routes the push to its handler by the `>` byte and never mistakes it for the next reply.

## HELLO with AUTH and SETNAME

`HELLO protover [AUTH user password] [SETNAME name]` switches protocol, authenticates and names the connection in one round trip, the way modern clients connect. `AUTH [user] password` on its own authenticates; with no password configured for the default user, as in the lab, it says so:

```console runnable
$ printf 'AUTH secret\r\n' | nc -N -w 2 localhost 6379 | sed -n l
-ERR AUTH <password> called without any password configured for the d\
efault user. Are you sure your configuration is correct?\r$

$ printf 'HELLO 3 SETNAME reporting-job\r\nECHO ---\r\nCLIENT GETNAME\r\n' | nc -N -w 2 localhost 6379 | sed -n l | sed -n '/^---\\r\$$/,$p'
---\r$
$13\r$
reporting-job\r$
```

Users and passwords are covered with ACLs in the security module.

```mistakes
- **Assuming RESP3 is on by default.** Every connection starts in RESP2; clients send HELLO 3.
- **Treating a push reply as the answer to the last command.** It arrives unasked; RESP3 marks it.
- **Parsing a sorted-set score as an integer in RESP3.** It is a double.
```

## Practice

```quiz
id: r3-double
question: How does ZSCORE's reply differ between RESP2 and RESP3?
options:
  - It does not
  - text: RESP2 sends a bulk string such as "1.5"; RESP3 sends a double ,1.5
    correct: true
  - RESP3 sends an integer
  - RESP2 sends a double
explain: RESP3 types the reply.
```

```quiz
id: r3-push
question: Why does push matter for clients?
options:
  - It is faster
  - text: Server-initiated messages are marked, so one connection can carry them and ordinary replies
    correct: true
  - It compresses replies
  - It replaces errors
explain: Pub/sub and invalidations use it.
```

```task
id: r3-map
title: A map on the wire
goal: |
  On one RESP3 connection made with `nc`, send `HELLO 3`, `ECHO ---` and `HGETALL r3:h` (a hash with two fields), and write everything after the `---` marker, made visible with `sed -n l`, to `~/lab/map.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL r3:h >/dev/null
  redis-cli HSET r3:h a 1 b 2 >/dev/null
hints:
  - "`printf 'HELLO 3\\r\\nECHO ---\\r\\nHGETALL r3:h\\r\\n' | nc -N -w 2 localhost 6379 | sed -n l | sed -n '/^---\\\\r\\$$/,$p' > ~/lab/map.txt`"
checks:
  - name: the hash came as a map of two
    run: sed -n 2p /home/learner/lab/map.txt
    expect: '%2\r$'
solution: |
  printf 'HELLO 3\r\nECHO ---\r\nHGETALL r3:h\r\n' | nc -N -w 2 localhost 6379 | sed -n l | sed -n '/^---\\r\$$/,$p' > ~/lab/map.txt
```
