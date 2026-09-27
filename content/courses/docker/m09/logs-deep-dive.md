---
id: logs-deep-dive
title: Logs in depth
summary: "`docker logs` is the first tool you reach for when something breaks, and it can do far more than dump everything. Learn how Docker captures output, how to read one stream, a time window or the last lines, add timestamps, and why an application that writes to log files shows nothing at all."
minutes: 14
objectives:
  - Explain what Docker captures, and why log files inside the container are invisible to it
  - Read the last lines, a time window, and live output with `-n`, `--since`, `--until` and `-f`
  - Separate stdout from stderr, and add timestamps with `-t`
  - Know how long logs live, and what `--details` adds
sources:
  - title: View container logs
    url: https://docs.docker.com/engine/logging/
  - title: docker container logs
    url: https://docs.docker.com/reference/cli/docker/container/logs/
resources:
  - title: "Configure logging drivers"
    url: https://docs.docker.com/engine/logging/configure/
    kind: docs
    note: "Where logs go and how long they are kept. The next lesson."
  - title: "Customize log driver output: tags"
    url: https://docs.docker.com/engine/logging/log_tags/
    kind: reference
    note: "Template the tag each log line carries when it is shipped elsewhere."
  - title: "The Twelve-Factor App: Logs"
    url: https://12factor.net/logs
    kind: article
    note: "The classic argument for treating logs as event streams on stdout, which is exactly what Docker expects."
---

## What Docker captures

Docker captures what the container's main process writes to **standard output** and **standard error**, nothing else. Every line is stored with the stream it came from and a timestamp.

```diagram log-flow
```

An application that writes to `/var/log/app.log` inside the container shows **nothing** in `docker logs`. Official images work around this: the nginx image links `/var/log/nginx/access.log` to `/dev/stdout` and `error.log` to `/dev/stderr`. For your own images, configure the app to log to the console, or link its log files the same way.

## Reading logs precisely

Start a container that writes to both streams every second:

```sh
docker run -d --name chatty busybox sh -c 'i=0; while true; do i=$((i+1)); echo "out $i"; echo "err $i" >&2; sleep 1; done'
```

```console
$ docker logs -t -n 3 chatty
2026-09-27T13:37:25.388629438Z err 4
2026-09-27T13:37:26.390911521Z out 5
2026-09-27T13:37:26.391045467Z err 5
```

| Option | Does |
| --- | --- |
| `-n 20`, `--tail 20` | only the last 20 lines, counted over **both** streams |
| `-f`, `--follow` | keep printing new lines until Ctrl-C |
| `-t`, `--timestamps` | prefix every line with its time, in UTC with nanoseconds |
| `--since 10m`, `--since 2026-09-27T13:00:00` | only lines after a time, relative or absolute |
| `--until 5m` | only lines before a time |
| `--details` | extra attributes, such as labels chosen with `--log-opt labels=...` |

`-f -n 0` is a common combination: follow new lines only, without the history.

## The two streams

`docker logs` writes the container's stdout to **its** stdout and the container's stderr to **its** stderr, so your shell can separate them:

```console
$ docker logs -n 4 chatty 2>/dev/null
out 4
out 5
```

Only two lines: `-n 4` picked the last four lines of both streams, and then the shell threw away the stderr half. When you merge the streams again, lines written at almost the same moment can come out in a slightly different order; `-t` timestamps are the reliable order. To save everything to one file, redirect both: `docker logs chatty > all.txt 2>&1`. Forgetting `2>&1` is the classic reason for a log file with half the lines missing, and for `grep` that "cannot find" an error message.

```quiz
id: logs-grep
question: "`docker logs web | grep ERROR` finds nothing, but the errors are clearly there when you run `docker logs web`. Why?"
options:
  - grep cannot read Docker output
  - text: The errors are on stderr, which the pipe does not carry; add `2>&1` before the pipe
    correct: true
  - The logs are compressed
  - "`docker logs` needs `-f`"
explain: "`docker logs web 2>&1 | grep ERROR` searches both streams."
```

## How long logs live

Logs belong to the container. They survive `docker stop` and restarts, and they are deleted with `docker rm`. With the default driver they also grow without limit, which the next lesson fixes.

```quiz
id: logs-lifetime
question: A container crashed during the night and is now in the Exited state. Can you still read what it printed?
options:
  - text: Yes, `docker logs` works on stopped containers until they are removed
    correct: true
  - No, logs are deleted when a container stops
  - Only with `-f`
  - Only if it was started with `--rm`
explain: "`--rm` would have removed the container, and its logs, as soon as it exited."
```

```command
id: logs-since-cmd
question: Show the log lines the container `api` wrote in the last 15 minutes, with timestamps.
accept:
  - docker logs -t --since 15m api
  - docker logs --since 15m -t api
  - docker logs --timestamps --since 15m api
  - docker container logs -t --since 15m api
  - docker logs --since=15m -t api
pattern: '^docker (container )?logs ((-t|--timestamps) --since[ =]15m|--since[ =]15m (-t|--timestamps)) api$'
```

```mistakes
- **Apps that log to files inside the container.** Docker never sees them.
- **Piping `docker logs` without `2>&1`**, losing stderr.
- **`docker logs` without `-n`** on a container that has run for weeks.
- **Expecting logs after `docker rm`.** Ship them elsewhere if you need them longer.
```

## Practice

```task
id: last5
title: The last five lines, with timestamps
goal: |
  Start `chatty` as shown in this lesson. Save its **last 5 lines**, from both streams, with timestamps, into `/root/lab/m09/last5.txt`.
hints:
  - "`docker logs -t -n 5 chatty > /root/lab/m09/last5.txt 2>&1`"
checks:
  - name: The file has 5 timestamped lines from chatty
    run: wc -l < /root/lab/m09/last5.txt | tr -d ' '; head -1 /root/lab/m09/last5.txt
    match: '5\n\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d+Z (out|err) \d+'
solution: |
  mkdir -p /root/lab/m09
  docker run -d --name chatty busybox sh -c 'i=0; while true; do i=$((i+1)); echo "out $i"; echo "err $i" >&2; sleep 1; done'
  sleep 4
  docker logs -t -n 5 chatty > /root/lab/m09/last5.txt 2>&1
```

```task
id: stderr-only
title: Only the errors
goal: |
  From the last **10** lines of `chatty`, save only the **stderr** lines into `/root/lab/m09/err.txt`. The button below starts `chatty` if it is not running.
hints:
  - Send stdout to `/dev/null` and stderr to the file.
setup: |
  mkdir -p /root/lab/m09
  docker inspect chatty >/dev/null 2>&1 || docker run -d --name chatty busybox sh -c 'i=0; while true; do i=$((i+1)); echo "out $i"; echo "err $i" >&2; sleep 1; done' >/dev/null
  docker start chatty >/dev/null; sleep 6
checks:
  - name: err.txt has only err lines, at most 10 and at least 4
    run: n=$(grep -c . /root/lab/m09/err.txt); bad=$(grep -vc '^err [0-9]*$' /root/lab/m09/err.txt); [ "$bad" = 0 ] && [ "$n" -ge 4 ] && [ "$n" -le 10 ] && echo ok
    expect: ok
solution: |
  docker logs -n 10 chatty 2> /root/lab/m09/err.txt > /dev/null
```

```exercise
id: errors-script
title: Recent errors from both streams
prompt: |
  Write `errors.sh CONTAINER MINUTES`. It prints the lines containing `ERROR` that the container wrote in the last `MINUTES` minutes, from **both** streams, each with its timestamp.

  The checker starts a container `noisy` that prints two `ERROR` lines, one of them on stderr, between `INFO` lines.
file: /root/lab/m09/errors.sh
lang: shell
starter: |
  #!/bin/sh
  # usage: errors.sh CONTAINER MINUTES
lint:
  - name: Uses --since
    match: '--since'
before: |
  docker rm -f noisy >/dev/null 2>&1
  docker run -d --name noisy busybox sh -c 'echo "INFO start"; echo "ERROR disk full" >&2; echo "INFO ok"; echo "ERROR timeout"; sleep 1d' >/dev/null
  sleep 1
checks:
  - name: Two ERROR lines, with timestamps
    run: sh /root/lab/m09/errors.sh noisy 5 | sed -E 's/^[0-9-]+T[0-9:.]+Z /TS /' | sort
    expect: |-
      TS ERROR disk full
      TS ERROR timeout
  - name: No INFO lines
    run: sh /root/lab/m09/errors.sh noisy 5 | grep -c INFO
    expect: "0"
solution: |
  #!/bin/sh
  # usage: errors.sh CONTAINER MINUTES
  docker logs -t --since "${2}m" "$1" 2>&1 | grep ERROR
```
