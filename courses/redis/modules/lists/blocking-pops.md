---
id: blocking-pops
title: Blocking pops
summary: "A worker should not poll an empty queue. BLPOP, BRPOP, BLMOVE, BLMPOP and BLMOVEM wait for an element instead, up to a timeout, and wake the longest-waiting client first. See what a blocked client looks like, how timeouts work in seconds with decimals, and why a worker always uses a finite timeout."
minutes: 30
objectives:
  - Wait for an element with `BLPOP` and `BRPOP` across several lists, with a timeout
  - Wait and move atomically with `BLMOVE`, and with `BLMOVEM` for several (8.10)
  - Wait on the first non-empty of several lists with `BLMPOP`
  - Read blocked clients in `INFO clients` and `CLIENT LIST`, and unblock one with `CLIENT UNBLOCK`
  - Say how waiting clients are served, and why `BRPOPLPUSH` is deprecated
sources:
  - title: "BLPOP"
    url: https://redis.io/docs/latest/commands/blpop/
  - title: "BLMOVE"
    url: https://redis.io/docs/latest/commands/blmove/
  - title: "BLMPOP"
    url: https://redis.io/docs/latest/commands/blmpop/
  - title: "BLMOVEM"
    url: https://redis.io/docs/latest/commands/blmovem/
  - title: "BRPOPLPUSH"
    url: https://redis.io/docs/latest/commands/brpoplpush/
---

## Waiting instead of polling

A worker that loops on `LPOP` against an empty queue sends a command every few milliseconds and does nothing. The blocking forms wait on the server instead: the client's connection is parked until an element arrives or the timeout passes, at no cost to anyone.

```console runnable
$ redis-cli RPUSH work job:1
(integer) 1

$ redis-cli BLPOP work 5
1) "work"
2) "job:1"

$ redis-cli BLPOP work 0.5
(nil)
```

The first `BLPOP` found an element at once and returned the list's name and the element. The second waited half a second on an empty list and returned nil. The timeout is in seconds and takes decimals since 6.0; 0 means wait for ever, which a lesson's commands never use, and workers should not either: a finite timeout lets the worker notice a shutdown or a lost connection.

## An element arrives while you wait

Start a waiting client in the background, then push:

```console runnable
$ (redis-cli BLPOP inbox 5 > ~/lab/got.txt) &

$ until [ "$(redis-cli INFO clients | grep -o 'blocked_clients:[0-9]*')" = blocked_clients:1 ]; do sleep 0.05; done

$ redis-cli CLIENT LIST | grep -o 'cmd=blpop[^ ]*'
cmd=blpop

$ redis-cli RPUSH inbox hello
(integer) 1

$ wait

$ cat ~/lab/got.txt
inbox
hello
```

While it waited, `INFO clients` counted it in `blocked_clients`, and `CLIENT LIST` showed it with `cmd=blpop`. The push woke it, and it returned at once with the element.

## Several lists, and who goes first

`BLPOP` and `BRPOP` take several keys and pop from the first non-empty one, in the order given, so the order is a priority:

```console runnable
$ redis-cli RPUSH low l1
(integer) 1

$ redis-cli BLPOP high low 1
1) "low"
2) "l1"
```

When several clients wait on the same list, the one that has waited longest is served first, first come first served. One push wakes one client; the others keep waiting.

## BLMOVE, BLMPOP, BLMOVEM

Each non-blocking command from the previous lesson has a blocking form with a timeout:

- **`BLMOVE source destination LEFT|RIGHT LEFT|RIGHT timeout`** waits for an element and moves it: the reliable-queue worker's main call.
- **`BLMPOP timeout numkeys key ... LEFT|RIGHT [COUNT n]`** waits on several lists and pops up to n from the first non-empty. The timeout comes first.
- **`BLMOVEM source destination LEFT|RIGHT LEFT|RIGHT timeout COUNT|EXACTLY n OBO|BULK`** (8.10) waits and moves several.

```console runnable
$ redis-cli RPUSH feed a b c
(integer) 3

$ redis-cli BLMOVE feed seen LEFT RIGHT 1
"a"

$ redis-cli BLMPOP 1 2 nothing feed LEFT COUNT 5
1) "feed"
2) 1) "b"
   2) "c"

$ redis-cli BLMOVEM feed seen LEFT RIGHT 0.5 COUNT 2 BULK
(nil)
```

The last call found `feed` empty, waited half a second, and returned nil. `BRPOPLPUSH` is the deprecated ancestor of `BLMOVE ... RIGHT LEFT`.

## Unblocking

`CLIENT UNBLOCK id` wakes a blocked client as if its timeout had passed, or with `ERROR` as if it had failed. An operator uses it to release workers before a shutdown:

```console runnable
$ (redis-cli BLPOP never 5 > ~/lab/unblocked.txt) &

$ until redis-cli CLIENT LIST | grep -q 'cmd=blpop'; do sleep 0.05; done

$ id=$(redis-cli CLIENT LIST | grep 'cmd=blpop' | grep -o 'id=[0-9]*' | cut -d= -f2); redis-cli CLIENT UNBLOCK $id
(integer) 1

$ wait; cat ~/lab/unblocked.txt
```

`CLIENT UNBLOCK` returned 1, and the waiting `BLPOP` returned nil at once, long before its five seconds.

## Inside a transaction or a script

A blocking command cannot block inside `MULTI` or a Lua script, because those must not wait. There it behaves like its non-blocking form with a timeout that has already passed: it returns nil if the list is empty.

```mistakes
- **Polling with `LPOP` in a loop.** Use a blocking pop with a timeout.
- **Using timeout 0 in a worker.** It may never return, so the worker cannot notice a shutdown. Use a few seconds and loop.
- **Expecting one push to wake every waiting client.** It wakes the one that waited longest.
- **Putting the timeout last in `BLMPOP`.** It comes first, before numkeys.
- **Expecting `BLPOP` to block inside `MULTI`.** It returns at once there.
```

## Practice

```quiz
id: bp-timeout
question: What does BLPOP q 2 return when q stays empty for two seconds?
options:
  - An error
  - text: nil, after waiting two seconds
    correct: true
  - An empty string
  - It waits for ever
explain: A finite timeout returns nil when it passes.
```

```quiz
id: bp-fairness
question: Three clients wait in BLPOP on the same list, and one element is pushed. Who gets it?
options:
  - All three
  - text: The client that has waited longest
    correct: true
  - A random one
  - The newest one
explain: Waiting clients are served first come first served, one per element.
```

```task
id: bp-worker-step
title: One worker step
goal: |
  Write a single command, as a worker's loop would send it, that waits up to 2 seconds for a job on `queue:img`, and moves it atomically from the head of `queue:img` to the tail of `queue:img:active`. Run it once: there is one job waiting.
setup: |
  redis-cli DEL queue:img queue:img:active >/dev/null
  redis-cli RPUSH queue:img img:42 >/dev/null
hints:
  - '`BLMOVE queue:img queue:img:active LEFT RIGHT 2`'
checks:
  - name: img:42 is active and the queue is empty
    run: redis-cli --raw LRANGE queue:img:active 0 -1; redis-cli --raw LLEN queue:img
    expect: |
      img:42
      0
solution: |
  redis-cli BLMOVE queue:img queue:img:active LEFT RIGHT 2
```

```task
id: bp-wait-for-it
title: Catch a late arrival
goal: |
  Start a client that waits up to 5 seconds for an element on `mailbox`, in the background, with its reply going to `~/lab/mail.txt`. Wait until the server counts it as blocked, then push `letter` onto `mailbox`, and wait for the background client to finish.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL mailbox >/dev/null
  rm -f /home/learner/lab/mail.txt
hints:
  - '`(redis-cli BLPOP mailbox 5 > ~/lab/mail.txt) &`'
  - "Wait with `until redis-cli CLIENT LIST | grep -q 'cmd=blpop'; do sleep 0.05; done`, push, then `wait`."
checks:
  - name: mail.txt has the list and the element
    run: cat /home/learner/lab/mail.txt
    expect: |
      mailbox
      letter
solution: |
  (redis-cli BLPOP mailbox 5 > ~/lab/mail.txt) &
  until redis-cli CLIENT LIST | grep -q 'cmd=blpop'; do sleep 0.05; done
  redis-cli RPUSH mailbox letter
  wait
```
