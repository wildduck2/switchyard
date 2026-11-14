---
id: mass-insertion
title: Mass insertion with --pipe
summary: "Load millions of keys fast by writing the Redis protocol yourself and streaming it with redis-cli --pipe: the RESP array of bulk strings every command travels as, generated with awk, sent in one stream, with the reply count and errors reported at the end and --pipe-timeout as a guard."
minutes: 25
objectives:
  - Write a command in the Redis protocol by hand
  - Generate protocol for many commands from data with `awk`
  - Load it with `redis-cli --pipe`, and read its summary
  - Spot errors in a mass load, and bound the wait with `--pipe-timeout`
sources:
  - title: "Pipelining"
    url: https://redis.io/docs/latest/develop/using-commands/pipelining/
  - title: "Redis serialization protocol"
    url: https://redis.io/docs/latest/develop/reference/protocol-spec/
---

## The protocol on the wire

Every command travels as a **RESP** array of bulk strings. `SET user:1 Ada` is:

```text
*3\r\n
$3\r\nSET\r\n
$6\r\nuser:1\r\n
$3\r\nAda\r\n
```

`*3` says three elements follow; each is `$` and its length in bytes, then the bytes; every line ends in `\r\n`. Because each string carries its length, values may contain spaces, newlines or any byte. The protocol module of the clients part covers RESP in full; this is all `--pipe` needs.

```console runnable
$ printf '*3\r\n$3\r\nSET\r\n$6\r\nuser:1\r\n$3\r\nAda\r\n' | redis-cli --pipe
All data transferred. Waiting for the last reply...
Last reply received from server.
errors: 0, replies: 1

$ redis-cli GET user:1
"Ada"
```

The lab's `user:1` hash was replaced by a string: `SET` overwrites whatever type the key held.

## Generating protocol

A data file of name and score pairs becomes `ZADD` commands with `awk`, counting each string's bytes with `length`:

```console runnable
$ seq 1 100000 | awk '{printf "player%d %d\n", $1, ($1 * 7919) % 100000}' > scores.txt; head -2 scores.txt
player1 7919
player2 15838

$ awk '{printf "*4\r\n$4\r\nZADD\r\n$5\r\nboard\r\n$%d\r\n%s\r\n$%d\r\n%s\r\n", length($2), $2, length($1), $1}' scores.txt > scores.resp

$ s=$(date +%s%N); redis-cli --pipe < scores.resp; e=$(date +%s%N); echo "$(( (e - s) / 1000000 )) ms"
All data transferred. Waiting for the last reply...
Last reply received from server.
errors: 0, replies: 100000
202 ms

$ redis-cli ZCARD board
(integer) 100000
```

A hundred thousand members in a fraction of a second. `length` counts characters, which equals bytes for ASCII; for text in other scripts use `LC_ALL=C awk` so it counts bytes.

## Errors in a load

`--pipe` counts the replies and the errors among them, and prints the first errors it meets. A load that hits a key of the wrong type:

```console runnable
$ printf 'newtags\nboard\n' | awk '{printf "*3\r\n$4\r\nSADD\r\n$%d\r\n%s\r\n$1\r\nx\r\n", length($1), $1}' | redis-cli --pipe
All data transferred. Waiting for the last reply...
WRONGTYPE Operation against a key holding the wrong kind of value
Last reply received from server.
errors: 1, replies: 2
```

The `SADD` to the new key `newtags` worked; the one to the sorted set `board` failed with `WRONGTYPE` and was counted, and the load went on. Check the summary line after every load.

`--pipe-timeout n` aborts if no reply arrives for `n` seconds after everything was sent (30 by default, 0 waits forever), so a script loading data never hangs on a stuck server.

## Why not a loop of commands?

A loop of `redis-cli SET ...` starts a process and pays a round trip per key. `redis-cli` reading plain commands from a file avoids the process start but still waits per command. `--pipe` streams the whole file and reads replies as they come: the server is never idle, and the load runs as fast as Redis can apply it. Client libraries do the same with their pipeline objects, in batches.

```mistakes
- **Counting characters instead of bytes.** A wrong length corrupts every command after it.
- **Forgetting the \r.** Each line ends in \r\n.
- **Ignoring the summary.** errors: N tells you how many commands failed.
- **Loading into a server you care about without a plan.** SET replaces keys of any type.
```

## Practice

```quiz
id: mi-format
question: How is the string "hello" written in a RESP command?
options:
  - '"hello"\r\n'
  - text: '$5\r\nhello\r\n'
    correct: true
  - '+hello\r\n'
  - ':5hello\r\n'
explain: A bulk string carries its byte length.
```

```quiz
id: mi-errors
question: A --pipe load reports errors 3, replies 1000. What happened?
options:
  - Nothing was written
  - text: 997 commands succeeded and 3 failed
    correct: true
  - The load stopped at the first error
  - 3 replies were lost
explain: Each command succeeds or fails on its own.
```

```task
id: mi-hashes
title: Load hashes
goal: |
  The file `~/lab/cities.txt` holds one city per line: an id, a name and a country. Load each as a hash `city:<id>` with fields `name` and `country`, using `redis-cli --pipe`.
setup: |
  mkdir -p /home/learner/lab
  printf '1 Lisbon PT\n2 Porto PT\n3 Madrid ES\n4 Paris FR\n' > /home/learner/lab/cities.txt
  redis-cli DEL city:1 city:2 city:3 city:4 >/dev/null
hints:
  - "Each command is `HSET city:<id> name <name> country <country>`: six strings, `*6`."
  - "Generate it with `awk` and `printf`, as the lesson did for `ZADD`, with `k = \"city:\" $1` as the key, and pipe it to `redis-cli --pipe`."
checks:
  - name: four city hashes
    run: redis-cli EXISTS city:1 city:2 city:3 city:4
    expect: "4"
  - name: Madrid is in ES
    run: redis-cli HMGET city:3 name country | tr '\n' ' '
    expect: "Madrid ES "
solution: |
  awk '{k = "city:" $1; printf "*6\r\n$4\r\nHSET\r\n$%d\r\n%s\r\n$4\r\nname\r\n$%d\r\n%s\r\n$7\r\ncountry\r\n$%d\r\n%s\r\n", length(k), k, length($2), $2, length($3), $3}' ~/lab/cities.txt | redis-cli --pipe
```
