---
id: resp2
title: RESP2 byte by byte
summary: "Read and write RESP2, the protocol every Redis client speaks: commands as arrays of bulk strings, and replies of five types, simple strings, errors, integers, bulk strings and arrays, with null bulk strings and nested arrays. Decode real replies, and see why length prefixes make the protocol fast and binary-safe."
minutes: 30
objectives:
  - Write a command as an array of bulk strings
  - Decode the five RESP2 reply types, and null
  - Read nested arrays, such as a hash or a scan reply
  - Explain why length prefixes make parsing fast and binary-safe
sources:
  - title: "Redis serialization protocol specification"
    url: https://redis.io/docs/latest/develop/reference/protocol-spec/
---

## Commands are arrays

A client sends every command as an **array** of **bulk strings**: `*` and the number of elements, then each element as `$` and its length in bytes, a line break, the bytes, a line break. Every line ends in `\r\n`. `SET greet hello` is:

```console runnable
$ printf '*3\r\n$3\r\nSET\r\n$5\r\ngreet\r\n$5\r\nhello\r\n' | nc -N -w 2 localhost 6379 | sed -n l
+OK\r$
```

Because each argument says how long it is, it may contain spaces, line breaks or any byte, and the server reads exactly that many bytes without looking for a terminator. [[pipelining]] built whole files of commands this way for `--pipe`.

## Five reply types

A reply's first byte says its type:

| Byte | Type | Example |
|---|---|---|
| `+` | simple string, a short status | `+OK` |
| `-` | error, a code and a message | `-ERR unknown command` |
| `:` | integer | `:42` |
| `$` | bulk string, length then bytes; `$-1` is null | `$5` `hello` |
| `*` | array, count then elements; `*-1` is a null array | `*2` ... |

One connection, one of each:

```console runnable
$ printf '*1\r\n$4\r\nPING\r\n*2\r\n$3\r\nGET\r\n$5\r\ngreet\r\n*2\r\n$4\r\nINCR\r\n$5\r\ngreet\r\n*2\r\n$4\r\nINCR\r\n$3\r\ncnt\r\n*2\r\n$3\r\nGET\r\n$6\r\nnosuch\r\n' | nc -N -w 2 localhost 6379 | sed -n l
+PONG\r$
$5\r$
hello\r$
-ERR value is not an integer or out of range\r$
:1\r$
$-1\r$
```

## Arrays and nesting

An array's elements can be any type, arrays included. A hash comes back as one flat array of field and value pairs, which the client turns into a map:

```console runnable
$ printf '*2\r\n$7\r\nHGETALL\r\n$9\r\nproduct:1\r\n' | nc -N -w 2 localhost 6379 | sed -n l | head -9
*16\r$
$4\r$
name\r$
$28\r$
Tyrell quiet ergonomic chair\r$
$8\r$
category\r$
$6\r$
office\r$
```

`*16` announces 16 elements, eight fields and eight values. `SCAN` nests: a two-element array, the next cursor and an array of keys:

```console runnable
$ printf '*6\r\n$4\r\nSCAN\r\n$1\r\n0\r\n$5\r\nMATCH\r\n$5\r\nuser:\r\n$5\r\nCOUNT\r\n$2\r\n10\r\n' | nc -N -w 2 localhost 6379 | sed -n l | head -3
*2\r$
$4\r$
1792\r$
```

RESP2 has no map, set, double or boolean: a client must know from the command that `HGETALL` returns pairs, `ZSCORE` a number in a string, `EXISTS` an integer used as true or false. RESP3, next, sends those types explicitly.

## Why it is fast

A reader of RESP never scans for delimiters inside a value: it reads a type byte and a number, then exactly that many bytes or elements. Parsing is a few comparisons per value, which is why even a scripting-language client spends little time on the protocol, and why a value can be any binary blob up to 512 MB.

```mistakes
- **Counting characters instead of bytes in $ lengths.** Non-ASCII text has more bytes than characters.
- **Expecting a hash to arrive as a map in RESP2.** It is a flat array of pairs.
- **Confusing $0 and $-1.** $0 is an empty string; $-1 is null.
```

## Practice

```quiz
id: r2-type
question: Which byte starts an integer reply?
options:
  - '+'
  - '$'
  - text: ':'
    correct: true
  - '*'
explain: '+ is a simple string, $ a bulk string, * an array.'
```

```quiz
id: r2-bytes
question: How is the argument "héllo" sent?
options:
  - $5 héllo
  - text: $6 héllo, since é is two bytes in UTF-8
    correct: true
  - +héllo
  - $-1
explain: Lengths count bytes.
```

```task
id: r2-write
title: Write a command by hand
goal: |
  Write the array form of `HSET r2:h field value` to `~/lab/cmd.resp`, send it with `nc`, and write the reply, made visible with `sed -n l`, to `~/lab/reply.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL r2:h >/dev/null
hints:
  - "`printf '*4\\r\\n$4\\r\\nHSET\\r\\n$4\\r\\nr2:h\\r\\n$5\\r\\nfield\\r\\n$5\\r\\nvalue\\r\\n' > ~/lab/cmd.resp`"
  - "`nc -N -w 2 localhost 6379 < ~/lab/cmd.resp | sed -n l > ~/lab/reply.txt`"
checks:
  - name: the hash was written
    run: redis-cli HGET r2:h field
    expect: value
  - name: the reply is :1
    run: cat /home/learner/lab/reply.txt
    expect: ':1\r$'
  - name: the command is an array
    run: head -c 2 /home/learner/lab/cmd.resp
    expect: "*4"
solution: |
  printf '*4\r\n$4\r\nHSET\r\n$4\r\nr2:h\r\n$5\r\nfield\r\n$5\r\nvalue\r\n' > ~/lab/cmd.resp
  nc -N -w 2 localhost 6379 < ~/lab/cmd.resp | sed -n l > ~/lab/reply.txt
```
