---
id: talking-with-nc
title: Talking to Redis with nc
summary: "Speak to Redis without a client: open a TCP connection with nc, type inline commands, send several in one go, and see every reply exactly as it crosses the wire, made visible with sed -n l. This is what every client library does underneath, and the way to debug one."
minutes: 20
objectives:
  - Send commands to Redis over a raw TCP connection with `nc`
  - Use the inline command form, and know its limits
  - Make the reply bytes visible, carriage returns included, with `sed -n l`
  - Explain what a client library adds on top
sources:
  - title: "Redis serialization protocol"
    url: https://redis.io/docs/latest/develop/reference/protocol-spec/
  - title: "Redis and the Gopher protocol"
    url: https://redis.io/docs/latest/develop/reference/gopher/
---

## A TCP connection

Redis listens on TCP port 6379 and speaks a plain text protocol. `nc` (netcat) opens a TCP connection, sends what it reads on standard input, and prints what comes back; `-N` closes the sending side when the input ends, and `-w 2` gives up after two idle seconds. Redis accepts **inline commands**, a line of words like a shell:

```console runnable
$ printf 'PING\r\n' | nc -N -w 2 localhost 6379
+PONG

$ printf 'SET greeting hello\r\nGET greeting\r\nINCR greeting\r\n' | nc -N -w 2 localhost 6379
+OK
$5
hello
-ERR value is not an integer or out of range
```

Three commands, three replies, in order: a status `+OK`, a bulk string of 5 bytes, and an error. That is all a client library does underneath: write commands to a socket, read replies.

## Seeing the bytes

Every line of the protocol ends in a carriage return and a line feed, `\r\n`, which a terminal hides. `sed -n l` prints lines unambiguously, with `\r` written out and `$` at each line end:

```console runnable
$ printf 'GET greeting\r\nGET nosuch\r\nINCR visits\r\nLRANGE nosuch 0 -1\r\n' | nc -N -w 2 localhost 6379 | sed -n l
$5\r$
hello\r$
$-1\r$
:1\r$
*0\r$
```

The missing key came back as `$-1`, RESP2's null, the integer as `:1`, and the empty list as an array of zero elements, `*0`. The next lesson decodes each type.

## Inline limits

Inline commands split on spaces and allow double quotes for arguments with spaces in them:

```console runnable
$ printf 'SET "two words" "x y"\r\nGET "two words"\r\n' | nc -N -w 2 localhost 6379
+OK
$3
x y
```

They cannot carry arbitrary bytes or very long values, and they are meant for humans testing by hand. Real clients send every command as an array of bulk strings, the form the next lesson shows, where each argument carries its length and can contain anything. Mixing them up is an easy mistake: a line starting with `$` is not a bulk string on its own, so Redis reads it as an inline command named `$4`:

```console runnable
$ printf '$4\r\nPING\r\n' | nc -N -w 2 localhost 6379
-ERR unknown command '$4'
+PONG
```

## Gopher

Redis once also answered the Gopher protocol, an early alternative to the web: a request line starting with `/` returned a key's value. The feature was removed, and the docs keep a page about it, [Redis and the Gopher protocol](https://redis.io/docs/latest/develop/reference/gopher/), for history. The point it made still holds: Redis is a TCP server with a protocol simple enough to speak by hand.

```mistakes
- **Ending lines with \n only.** Redis accepts it for inline commands, but the protocol uses \r\n; send both.
- **Sending binary values inline.** Use the array form, where each argument carries its length.
- **Leaving nc open.** Without -N or -w, nc waits for more input; give it a way to finish.
```

## Practice

```quiz
id: tn-reply
question: What does $-1 mean in a RESP2 reply?
options:
  - An error
  - text: A null bulk string, such as GET on a missing key
    correct: true
  - The number -1
  - An empty string
explain: An empty string is $0.
```

```quiz
id: tn-inline
question: Why do clients not use inline commands?
options:
  - They are slower
  - text: They cannot carry arbitrary bytes; the array form gives each argument a length
    correct: true
  - Redis rejects them
  - They are deprecated
explain: Inline is for humans testing by hand.
```

```task
id: tn-raw
title: A raw conversation
goal: |
  With `nc`, send `SET tn:key 42` and `INCRBY tn:key 8` as inline commands on one connection, and write the replies, made visible with `sed -n l`, to `~/lab/raw.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL tn:key >/dev/null
hints:
  - "`printf 'SET tn:key 42\\r\\nINCRBY tn:key 8\\r\\n' | nc -N -w 2 localhost 6379 | sed -n l > ~/lab/raw.txt`"
checks:
  - name: the replies are +OK and :50
    run: cat /home/learner/lab/raw.txt
    expect: |
      +OK\r$
      :50\r$
solution: |
  printf 'SET tn:key 42\r\nINCRBY tn:key 8\r\n' | nc -N -w 2 localhost 6379 | sed -n l > ~/lab/raw.txt
```
