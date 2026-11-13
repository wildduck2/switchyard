---
id: mass-insertion
title: Mass insertion with --pipe
summary: "Load millions of keys fast: why one command per redis-cli call is slow, how --pipe streams raw protocol and counts the replies, how to generate that protocol yourself, and what --pipe-timeout and the error count tell you. The course's own lab data is loaded this way."
minutes: 35
objectives:
  - Explain why a loop of `redis-cli SET` calls is slow
  - Load a file of commands with `redis-cli --pipe`, and read its summary
  - Write commands in the RESP protocol by hand, and say why plain text also works
  - Read the errors and replies counts, and what `--pipe-timeout` is for
  - Load binary values safely
sources:
  - title: "Bulk loading"
    url: https://redis.io/docs/latest/develop/clients/patterns/bulk-loading/
  - title: "Redis serialization protocol specification"
    url: https://redis.io/docs/latest/develop/reference/protocol-spec/
---

## One process per command is slow

A shell loop that calls `redis-cli SET` starts a process, opens a connection, sends one command, waits for the answer and closes, every time:

```console runnable
$ time (for i in $(seq 1 300); do redis-cli SET loop:$i $i > /dev/null; done)

real	0m0.466s
user	0m0.119s
sys	0m0.345s
```

Most of that time is starting processes and waiting for round trips, not Redis working. Sending all the commands down one connection without waiting for each answer is called **pipelining**, and `--pipe` does it for a whole file.

## --pipe

`--pipe` reads commands from standard input, writes them to the server as fast as it can, reads the replies as they come, and at the end prints a summary:

```console runnable
$ for i in $(seq 1 300); do echo "SET pipe:$i $i"; done > ~/lab/cmds.txt

$ time redis-cli --pipe < ~/lab/cmds.txt
All data transferred. Waiting for the last reply...
Last reply received from server.
errors: 0, replies: 300

real	0m0.003s
user	0m0.002s
sys	0m0.001s

$ redis-cli GET pipe:300
"300"
```

`All data transferred. Waiting for the last reply...` means everything was sent; `Last reply received from server.` that the last one came back; `errors: 0, replies: 300` counts them. To know when the last reply arrived, redis-cli sends one extra `ECHO` with a random 20-byte marker after the data and waits until that marker comes back. It is many times faster than the loop, and the gap grows with the number of commands.

## The protocol

A line such as `SET pipe:1 1` is an **inline command**, which the server accepts for convenience but which cannot hold spaces, newlines or binary bytes inside a value. The reliable form is RESP, the protocol itself. Each command is an array of bulk strings:

```console runnable
$ printf '*3\r\n$3\r\nSET\r\n$5\r\nresp1\r\n$11\r\nhello world\r\n' | redis-cli --pipe
All data transferred. Waiting for the last reply...
Last reply received from server.
errors: 0, replies: 1

$ redis-cli GET resp1
"hello world"
```

`*3` says three elements follow. Each element is `$` and its length in bytes, then the bytes, each part ending in `\r\n`. The value `hello world` has a space in it, which the length makes harmless. This is how the course's lab data was built: a program wrote every command in RESP to `lab.resp`, and the add-on loaded it with `redis-cli --pipe`:

```console runnable
$ head -c 120 /usr/local/share/redis-lab/lab.resp | od -c | head -8
0000000   *   1   4  \r  \n   $   4  \r  \n   H   S   E   T  \r  \n   $
0000020   6  \r  \n   u   s   e   r   :   1  \r  \n   $   4  \r  \n   n
0000040   a   m   e  \r  \n   $   1   2  \r  \n   T   a   r   a       F
0000060   i   s   c   h   e   r  \r  \n   $   5  \r  \n   e   m   a   i
0000100   l  \r  \n   $   2   5  \r  \n   t   a   r   a   .   f   i   s
0000120   c   h   e   r   1   @   e   x   a   m   p   l   e   .   c   o
0000140   m  \r  \n   $   7  \r  \n   c   o   u   n   t   r   y  \r  \n
0000160   $   2  \r  \n   M   X  \r  \n
```

The first command is `HSET user:1 name ...`, written as `*14`, an array of 14 bulk strings.

## Errors

A failing command does not stop `--pipe`. It counts the error, prints the server's message, and goes on:

```console runnable
$ printf 'SET a 1\nINCR a\nLPUSH a x\nSET b 2\n' | redis-cli --pipe
All data transferred. Waiting for the last reply...
WRONGTYPE Operation against a key holding the wrong kind of value
Last reply received from server.
errors: 1, replies: 4
```

`LPUSH` on a string failed, the other three worked, and the summary says `errors: 1, replies: 4`. A load script checks that `errors` is 0.

`--pipe-timeout n` (30 seconds by default) aborts if no reply arrives for that long after all the data is sent, which turns a stuck server into an error instead of a hang. `0` waits for ever.

## Binary values

Values with arbitrary bytes, such as the articles' vectors, can only go in by RESP or by `-x`. A program writes the bulk string's length and its raw bytes, and nothing has to be escaped:

```console runnable
$ redis-cli STRLEN nonexistent
(integer) 0

$ redis-cli HSTRLEN doc:1 embedding
(integer) 1536
```

Each vector is 1,536 bytes: 384 numbers of 4 bytes each, written as they are.

```mistakes
- **Loading data with a loop of redis-cli calls.** Each call costs a process and a round trip. Generate a file and use `--pipe`.
- **Writing values with spaces as inline commands.** The space splits the value into two arguments. Use RESP with lengths.
- **Not reading the summary.** A load can finish with errors in it. Check `errors: 0`.
- **Counting characters instead of bytes in RESP.** `$` takes the length in bytes: `é` is two bytes in UTF-8.
```

## Practice

```quiz
id: pipe-why
question: Why is redis-cli --pipe so much faster than a loop of redis-cli calls?
options:
  - It uses a faster protocol
  - text: It sends all the commands down one connection without waiting for each reply
    correct: true
  - It skips persistence
  - It runs the commands in parallel threads on the server
explain: The loop pays a process start and a round trip per command; the pipe pays them once.
```

```quiz
id: pipe-resp
question: In RESP, how is the argument hello world written?
options:
  - '"hello world"'
  - text: $11, then hello world, each part followed by \r\n
    correct: true
  - hello\ world
  - '*2 hello world'
explain: A bulk string is $ and its length in bytes, then the bytes; nothing inside needs escaping.
```

```task
id: pipe-load
title: Load a thousand keys
goal: |
  Load the keys `bulk:1` to `bulk:1000` into the server, each holding its own number as the value (so `bulk:42` holds `42`), with one `redis-cli --pipe` run, not a loop of redis-cli calls.
setup: mkdir -p /home/learner/lab
hints:
  - 'Write the commands to a file with a shell loop of `echo`, then `redis-cli --pipe < file`.'
checks:
  - name: there are 1000 bulk keys
    run: redis-cli --scan --pattern 'bulk:*' | wc -l | tr -d ' '
    expect: "1000"
  - name: bulk:1 and bulk:1000 hold their numbers
    run: redis-cli --raw MGET bulk:1 bulk:1000
    expect: |
      1
      1000
solution: |
  for i in $(seq 1 1000); do echo "SET bulk:$i $i"; done > ~/lab/bulk.txt
  redis-cli --pipe < ~/lab/bulk.txt
```

```task
id: pipe-resp-task
title: A value with a newline
goal: |
  Store the value `first line`, a newline, then `second line` (22 bytes, no newline at the end) at the key `twolines`, by writing the command in RESP and sending it with `redis-cli --pipe`.
setup: mkdir -p /home/learner/lab
hints:
  - 'The value is 10 + 1 + 11 = 22 bytes: `$22`.'
  - "`printf '*3\\r\\n$3\\r\\nSET\\r\\n$8\\r\\ntwolines\\r\\n$22\\r\\nfirst line\\nsecond line\\r\\n'`"
checks:
  - name: twolines is 22 bytes
    run: redis-cli --raw STRLEN twolines
    expect: "22"
  - name: its second line is second line
    run: redis-cli --raw GET twolines | sed -n 2p
    expect: second line
solution: |
  printf '*3\r\n$3\r\nSET\r\n$8\r\ntwolines\r\n$22\r\nfirst line\nsecond line\r\n' | redis-cli --pipe
```
