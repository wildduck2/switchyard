---
id: killing-scripts
title: Long-running scripts and SCRIPT KILL
summary: "A script blocks the whole server while it runs. See other clients wait, then get BUSY after busy-reply-threshold, stop a read-only script with SCRIPT KILL, and meet UNKILLABLE: a script that already wrote cannot be stopped without SHUTDOWN NOSAVE. Then keep scripts short."
minutes: 20
objectives:
  - Explain why a long script blocks every client
  - Read the BUSY reply and the `busy-reply-threshold` setting
  - Stop a script with `SCRIPT KILL`, and know when it refuses with UNKILLABLE
  - Design scripts that stay short
sources:
  - title: "SCRIPT KILL"
    url: https://redis.io/docs/latest/commands/script-kill/
  - title: "Scripting with Lua: execution limits"
    url: https://redis.io/docs/latest/develop/programmability/eval-intro/
---

## A script holds the server

A script's atomicity has a cost: while it runs, Redis runs nothing else. A script that loops for seconds stalls every client for seconds. Redis protects itself with a threshold, `busy-reply-threshold` (5,000 ms by default, formerly `lua-time-limit`): until a script has run that long, other clients simply wait; after it, Redis starts answering them with `BUSY` and accepts `SCRIPT KILL`.

The threshold is lowered to one second here so the demonstration is quick:

```console runnable
$ redis-cli CONFIG SET busy-reply-threshold 1000
OK
```

## BUSY and SCRIPT KILL

A script that spins for four seconds, started in the background, and a client that pings it:

```console runnable
$ (redis-cli EVAL "local stop = redis.call('TIME')[1] + 4; while tonumber(redis.call('TIME')[1]) < stop do end; return 'done'" 0 > spin.out 2>&1 &) ; sleep 0.3; redis-cli PING
(error) BUSY Redis is busy running a script. You can only call SCRIPT KILL or SHUTDOWN NOSAVE.

$ redis-cli SCRIPT KILL; sleep 0.2; redis-cli PING; cat spin.out
OK
PONG
ERR Script killed by user with SCRIPT KILL... script: 9792d374b27f6aea5211b68b5b156beceb0080c7, on @user_script:1.
```

The `PING` sent at 0.3 seconds waited until the threshold passed, then got `BUSY`. `SCRIPT KILL` stopped the script; its client received an error, and the server answered again.

## UNKILLABLE

`SCRIPT KILL` only stops a script that has not written anything yet. Stopping one half way through its writes would leave the data half changed and break the promise that scripts are atomic:

```console runnable
$ (redis-cli EVAL "redis.call('SET', 'touched', 1); local stop = redis.call('TIME')[1] + 3; while tonumber(redis.call('TIME')[1]) < stop do end; return 'done'" 0 > write.out 2>&1 &) ; sleep 1.3; redis-cli SCRIPT KILL
(error) UNKILLABLE Sorry the script already executed write commands against the dataset. You can either wait the script termination or kill the server in a hard way using the SHUTDOWN NOSAVE command.

$ until [ -s write.out ]; do sleep 0.2; done; cat write.out; redis-cli PING
done
PONG
```

The only options were to wait, as here, or `SHUTDOWN NOSAVE`, which stops the server and loses every write since the last save. A script stuck in an endless loop after a write leaves only the second.

```console runnable
$ redis-cli CONFIG SET busy-reply-threshold 5000
OK
```

## Keeping scripts short

- Bound every loop by its input: iterate over `ARGV` or a key's members, never "until something happens".
- Do heavy work in pieces: a script that processes 1,000 items per call, called repeatedly with a cursor, keeps each call short.
- Validate before the first write, so an error stops the script while it is still killable.
- Watch the slow log, which the operations part covers, for scripts that creep up in time.

`FUNCTION KILL`, in the next module, does the same for functions.

```mistakes
- **Looping until a condition outside the script changes.** Nothing else can run, so it never will.
- **Writing first, validating later.** A script that has written cannot be killed.
- **Raising busy-reply-threshold to hide slow scripts.** Clients wait the whole time anyway.
- **Using SHUTDOWN NOSAVE casually.** It loses every write since the last save.
```

## Practice

```quiz
id: ks-before
question: A script has run for 2 seconds with the default threshold. What do other clients see?
options:
  - BUSY
  - text: Their commands wait
    correct: true
  - Their commands run
  - Disconnection
explain: BUSY starts after busy-reply-threshold, 5 seconds by default.
```

```quiz
id: ks-unkillable
question: Why does SCRIPT KILL refuse a script that has written?
options:
  - It is too fast
  - text: Stopping it would leave a half-applied change, breaking atomicity
    correct: true
  - Writes are replicated
  - It is a bug
explain: Wait for it, or SHUTDOWN NOSAVE.
```

```task
id: ks-kill
title: Kill a runaway
goal: |
  A read-only script started in the background is spinning for two minutes, and the server answers `BUSY`. Stop it, so that `redis-cli PING` answers `PONG` again.
setup: |
  redis-cli CONFIG SET busy-reply-threshold 500 >/dev/null
  (redis-cli EVAL "local stop = redis.call('TIME')[1] + 120; while tonumber(redis.call('TIME')[1]) < stop do end; return 'done'" 0 >/dev/null 2>&1 &)
  i=0; until [ "$(redis-cli PING 2>&1 | cut -c1-4)" = BUSY ] || [ $i -ge 50 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`redis-cli SCRIPT KILL`"
checks:
  - name: the server answers again
    run: i=0; until [ "$(redis-cli PING 2>&1)" = PONG ] || [ $i -ge 20 ]; do sleep 0.1; i=$((i+1)); done; redis-cli PING; redis-cli CONFIG SET busy-reply-threshold 5000 > /dev/null
    expect: PONG
solution: |
  redis-cli SCRIPT KILL
```
