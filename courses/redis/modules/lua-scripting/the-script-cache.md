---
id: the-script-cache
title: The script cache
summary: "Stop sending a script's text on every call: Redis caches every script by the SHA1 of its body, SCRIPT LOAD adds one without running it, EVALSHA runs it by hash, NOSCRIPT tells the client to send the text once, SCRIPT EXISTS checks, and SCRIPT FLUSH empties the cache. See that the cache is lost on restart and not replicated, and how clients handle it."
minutes: 25
objectives:
  - Explain the script cache and the SHA1 that names each script
  - Load a script with `SCRIPT LOAD` and run it with `EVALSHA`
  - Handle `NOSCRIPT` the way clients do
  - Check and empty the cache with `SCRIPT EXISTS` and `SCRIPT FLUSH`
  - Know what clears the cache, and what EVAL-cached scripts can lose
sources:
  - title: "Scripting with Lua: script cache"
    url: https://redis.io/docs/latest/develop/programmability/eval-intro/
  - title: "SCRIPT LOAD"
    url: https://redis.io/docs/latest/commands/script-load/
  - title: "EVALSHA"
    url: https://redis.io/docs/latest/commands/evalsha/
---

## Scripts by hash

Every script Redis runs is compiled and kept in the **script cache**, named by the SHA1 hash of its text. `SCRIPT LOAD script` adds one without running it and returns the hash; `EVALSHA sha numkeys ...` runs it by hash, so the client sends 40 hex characters instead of the whole script:

```console runnable
$ sha=$(redis-cli SCRIPT LOAD "return redis.call('INCR', KEYS[1])"); echo $sha
61636018f4e6b5817b89791bbed242f93fa089e3

$ redis-cli EVALSHA $sha 1 hits
(integer) 1

$ redis-cli EVALSHA $sha 1 hits
(integer) 2

$ echo -n "return redis.call('INCR', KEYS[1])" | sha1sum
61636018f4e6b5817b89791bbed242f93fa089e3  -
```

The hash is plain SHA1 of the body, so a client can compute it without asking Redis. Scripts run with `EVAL` are cached the same way.

## NOSCRIPT

A hash the cache does not hold fails with `NOSCRIPT`:

```console runnable
$ redis-cli EVALSHA 0000000000000000000000000000000000000000 0
(error) NOSCRIPT No matching script. Please use EVAL.
```

Client libraries handle this for you: they call `EVALSHA` first and, on `NOSCRIPT`, send the full script with `EVAL` (which caches it) and carry on. The cache is empty after a restart, so the first call after one always takes the slow path.

## SCRIPT EXISTS and SCRIPT FLUSH

`SCRIPT EXISTS sha...` returns 1 or 0 per hash. `SCRIPT FLUSH [ASYNC|SYNC]` empties the cache, in the background or at once:

```console runnable
$ redis-cli SCRIPT EXISTS $sha 0000000000000000000000000000000000000000
1) (integer) 1
2) (integer) 0

$ redis-cli SCRIPT FLUSH ASYNC
OK

$ redis-cli SCRIPT EXISTS $sha
1) (integer) 0

$ redis-cli INFO memory | grep -E '^(number_of_cached_scripts|used_memory_scripts_eval):'
used_memory_scripts_eval:0
number_of_cached_scripts:0
```

`INFO` reports the number of cached scripts and their memory. The `SCRIPT` command's other subcommands, `KILL` and `DEBUG`, have lessons of their own.

## What the cache is not

- **Not persistent.** It is lost on restart, and not saved in RDB or AOF files.
- **Not replicated as a cache.** Replicas receive the effects of scripts, not the scripts, so a hash loaded on the primary may be missing on a replica: `EVALSHA_RO` there can fail with `NOSCRIPT`.
- **Not unlimited for EVAL.** Scripts cached by `EVAL` may be evicted when there are very many of them, which `INFO stats`' `evicted_scripts` counts; scripts loaded with `SCRIPT LOAD` are not evicted. A script with values pasted into its text is a new script every time and fills the cache: pass values in `ARGV` instead.

For code that should survive restarts and replicate as code, Redis has **functions**, the next module.

```mistakes
- **Pasting values into the script text.** Every variant is a new cached script; pass them in ARGV.
- **Assuming a loaded hash survives a restart.** Handle NOSCRIPT by sending EVAL.
- **Expecting EVALSHA to work on a replica because it works on the primary.** The cache is per server.
- **Running SCRIPT FLUSH on a busy server casually.** Every client then pays the EVAL fallback.
```

## Practice

```quiz
id: sc-noscript
question: A client gets NOSCRIPT from EVALSHA. What should it do?
options:
  - Give up
  - text: Send the script with EVAL, which runs and caches it
    correct: true
  - Run SCRIPT FLUSH
  - Restart Redis
explain: Client libraries do this automatically.
```

```quiz
id: sc-sha
question: How is a script's hash computed?
options:
  - Redis assigns a random id
  - text: The SHA1 of the script's text
    correct: true
  - The SHA1 of its keys
  - A counter
explain: A client can compute it itself.
```

```task
id: sc-load
title: Load and call
goal: |
  Load the script `return redis.call('LPUSH', KEYS[1], ARGV[1])` into the cache, write its hash to `~/lab/sha.txt`, and call it by hash to push `job:1` onto `queue`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL queue >/dev/null
  redis-cli SCRIPT FLUSH >/dev/null
hints:
  - "`redis-cli SCRIPT LOAD \"return redis.call('LPUSH', KEYS[1], ARGV[1])\" > ~/lab/sha.txt`"
  - "`redis-cli EVALSHA $(cat ~/lab/sha.txt) 1 queue job:1`"
checks:
  - name: the hash is cached
    run: redis-cli SCRIPT EXISTS "$(cat /home/learner/lab/sha.txt)"
    expect: "1"
  - name: the hash is the script's SHA1
    run: test "$(cat /home/learner/lab/sha.txt)" = "$(printf '%s' "return redis.call('LPUSH', KEYS[1], ARGV[1])" | sha1sum | cut -d' ' -f1)" && echo match
    expect: match
  - name: the job was pushed
    run: redis-cli LRANGE queue 0 -1
    expect: job:1
solution: |
  redis-cli SCRIPT LOAD "return redis.call('LPUSH', KEYS[1], ARGV[1])" > ~/lab/sha.txt
  redis-cli EVALSHA $(cat ~/lab/sha.txt) 1 queue job:1
```
