---
id: round-trips
title: Round trips and pipelining
summary: "See where a client's time goes: every command waits a network round trip for its reply. Measure the round trip with redis-cli --latency, send 20,000 commands one at a time and pipelined and compare the clock, and learn how pipelining differs from transactions and scripts, which change atomicity rather than round trips."
minutes: 30
objectives:
  - Explain a round trip, and why it, not Redis, usually limits a client
  - Measure round-trip latency with `redis-cli --latency` and `--latency-history`
  - Measure the effect of pipelining on many commands, and on throughput with `redis-benchmark -P`
  - Explain what pipelining guarantees and what it does not
  - Choose between a pipeline, a transaction and a script
sources:
  - title: "Pipelining"
    url: https://redis.io/docs/latest/develop/using-commands/pipelining/
  - title: "redis-cli latency"
    url: https://redis.io/docs/latest/develop/tools/cli/
---

## A round trip per command

A client sends a command and waits for the reply before sending the next. The time from send to reply is a **round trip**: the request crosses the network, Redis runs the command, the reply crosses back. Redis runs a `SET` in a microsecond or so; the network takes far longer, a few tens of microseconds on one machine, half a millisecond inside a data centre, tens of milliseconds across a continent. A client doing one command at a time spends almost all of its time waiting.

**Pipelining** sends many commands without waiting, then reads all the replies. The commands still run one by one, in order, but the client pays one round trip for the whole batch:

```figure round-trips
One at a time, each command waits a full round trip; pipelined, three commands share one.
```

## Measuring the round trip

`redis-cli --latency` sends `PING` in a loop and reports the minimum, maximum and average round trip in milliseconds, and the number of samples. In a terminal it runs until interrupted; `--raw` prints one line after about a second and stops:

```console runnable
$ timeout 5 redis-cli --latency --raw
0.128 2.018 0.238 88
```

Here the client and server share a machine, so a round trip is a fraction of a millisecond. `--latency-history -i n` starts a fresh measurement every `n` seconds, which shows latency changing over time. With `--raw` it prints a running line per sample and a marker at the end of each interval; the `grep`s keep each interval's final line:

```console runnable
$ timeout 3 redis-cli --latency-history -i 1 --raw | grep -B1 'seconds range' | grep -v -e '^--$' -e 'seconds range'
0.131 0.446 0.216 85
0.136 1.997 0.289 86
```

## 20,000 commands, two ways

`redis-cli` reads commands from standard input when it is not a terminal, and sends them one at a time, waiting for each reply. 20,000 `SET`s that way:

```console runnable
$ seq 1 20000 | sed 's/.*/SET k:& &/' > cmds.txt; head -2 cmds.txt
SET k:1 1
SET k:2 2

$ s=$(date +%s%N); redis-cli < cmds.txt > /dev/null; e=$(date +%s%N); echo "one at a time: $(( (e - s) / 1000000 )) ms"
one at a time: 1689 ms
```

`redis-cli --pipe` sends everything first and reads the replies afterwards. It takes commands in the Redis protocol itself, which the mass-insertion lesson of this module explains; `awk` writes it here:

```console runnable
$ awk '{printf "*3\r\n$3\r\nSET\r\n$%d\r\n%s\r\n$%d\r\n%s\r\n", length($2), $2, length($3), $3}' cmds.txt > cmds.resp

$ s=$(date +%s%N); redis-cli --pipe < cmds.resp; e=$(date +%s%N); echo "pipelined: $(( (e - s) / 1000000 )) ms"
All data transferred. Waiting for the last reply...
Last reply received from server.
errors: 0, replies: 20000
pipelined: 21 ms
```

The same 20,000 commands took about a hundredth of the time. On a real network, with round trips ten or a hundred times longer, the gap grows in proportion. Client libraries expose pipelines directly; the client modules show them.

`redis-benchmark`, which the performance module covers in full, shows the same effect as throughput. `-P 16` sends 16 requests per round trip on each of its connections:

```console runnable
$ redis-benchmark --csv -t set -n 100000 -P 1
"test","rps","avg_latency_ms","min_latency_ms","p50_latency_ms","p95_latency_ms","p99_latency_ms","max_latency_ms"
"SET","101522.84","0.314","0.064","0.239","0.703","1.375","28.079"

$ redis-benchmark --csv -t set -n 100000 -P 16
"test","rps","avg_latency_ms","min_latency_ms","p50_latency_ms","p95_latency_ms","p99_latency_ms","max_latency_ms"
"SET","769230.81","0.906","0.200","0.807","1.735","2.663","5.495"
```

The second column is requests per second: several times higher pipelined. The latency columns rose too, because each request now waits for the others in its batch, which is why pipelining suits bulk work and not a single interactive request.

## What a pipeline does and does not do

A pipeline changes how commands travel, nothing else:

- The commands run in order, but **other clients' commands can run between them**. A pipeline is not atomic.
- Each command succeeds or fails on its own; a failure does not stop the rest.
- The server queues every reply until the client reads them, so a pipeline of millions should be sent in batches of, say, a few thousand, to keep that buffer small.
- A pipelined command cannot depend on an earlier one's reply, since the client has not read it yet.

## Pipeline, transaction or script?

| | Saves round trips | Atomic | Can use earlier results |
|---|---|---|---|
| Pipeline | yes | no | no |
| Transaction (`MULTI`/`EXEC`) | yes, when pipelined | yes | no |
| Script or function | yes | yes | yes, inside Redis |

Use a pipeline to send many independent commands fast. Use a transaction when a group must apply without other clients' commands in between; the next module covers it. Use a script or function when the logic must read a value and decide what to write, all on the server; the modules after that cover them. They combine: a transaction is usually pipelined, and many script calls can be pipelined too.

```mistakes
- **Blaming Redis for a slow client.** Measure the round trip first; it usually dominates.
- **Treating a pipeline as atomic.** Other clients' commands can run between its commands.
- **Pipelining millions of commands at once.** Replies queue on the server; send in batches.
- **Expecting a pipelined command to see an earlier reply.** Replies are read after everything is sent.
```

## Practice

```quiz
id: rt-atomic
question: A client pipelines INCR a and INCR b. Can another client's command run between them?
options:
  - No, pipelines are atomic
  - text: Yes; a pipeline saves round trips but is not atomic
    correct: true
  - Only on a replica
  - Only with WATCH
explain: Use MULTI/EXEC for atomicity.
```

```quiz
id: rt-why
question: Why does pipelining speed up 10,000 SETs so much?
options:
  - Redis runs them in parallel
  - text: The client pays one round trip for the batch instead of one per command
    correct: true
  - The commands are compressed
  - Redis skips the replies
explain: The commands still run one by one.
```

```task
id: rt-load
title: Load with a pipe
goal: |
  Write the protocol for `SET color:1 red`, `SET color:2 green` and `SET color:3 blue` to `~/lab/colors.resp`, then load it with `redis-cli --pipe`. The file must hold the Redis protocol, not plain commands.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL color:1 color:2 color:3 >/dev/null
hints:
  - "`printf 'SET color:1 red\\nSET color:2 green\\nSET color:3 blue\\n' | awk '{printf \"*3\\r\\n$3\\r\\nSET\\r\\n$%d\\r\\n%s\\r\\n$%d\\r\\n%s\\r\\n\", length($2), $2, length($3), $3}' > ~/lab/colors.resp`"
  - "`redis-cli --pipe < ~/lab/colors.resp`"
checks:
  - name: the three keys are set
    run: redis-cli MGET color:1 color:2 color:3 | tr '\n' ' '
    expect: "red green blue "
  - name: the file is in the Redis protocol
    run: head -c 2 /home/learner/lab/colors.resp
    expect: "*3"
solution: |
  printf 'SET color:1 red\nSET color:2 green\nSET color:3 blue\n' | awk '{printf "*3\r\n$3\r\nSET\r\n$%d\r\n%s\r\n$%d\r\n%s\r\n", length($2), $2, length($3), $3}' > ~/lab/colors.resp
  redis-cli --pipe < ~/lab/colors.resp
```
