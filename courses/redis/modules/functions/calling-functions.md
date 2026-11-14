---
id: calling-functions
title: FCALL and FCALL_RO
summary: "Call functions by name with FCALL, passing key names and arguments as EVAL does; call read-only functions with FCALL_RO, which refuses any function not registered with no-writes; and see what happens to unknown functions, errors inside a function, and functions sharing helpers inside one library."
minutes: 25
objectives:
  - Call a function with `FCALL name numkeys key... arg...`
  - Call a `no-writes` function with `FCALL_RO`, and know why it refuses others
  - Share code between functions in one library
  - Handle errors from a function
sources:
  - title: "FCALL"
    url: https://redis.io/docs/latest/commands/fcall/
  - title: "FCALL_RO"
    url: https://redis.io/docs/latest/commands/fcall_ro/
---

## FCALL

`FCALL function numkeys key... arg...` calls a function, with the same split between keys and arguments as `EVAL`:

```console runnable
$ printf '#!lua name=counters\n'"local function incr_capped(keys, args)\n  local n = redis.call('INCR', keys[1])\n  if n > tonumber(args[1]) then redis.call('SET', keys[1], args[1]); return tonumber(args[1]) end\n  return n\nend\nlocal function peek(keys, args) return redis.call('GET', keys[1]) end\nredis.register_function('incr_capped', incr_capped)\nredis.register_function{function_name='peek', callback=peek, flags={'no-writes'}}\n" > counters.lua; redis-cli FUNCTION LOAD "$(cat counters.lua)"
"counters"

$ for i in 1 2 3 4; do redis-cli FCALL incr_capped 1 tries 3; done
(integer) 1
(integer) 2
(integer) 3
(integer) 3

$ redis-cli FCALL nosuch 0
(error) ERR Function not found
```

The fourth call stayed at the cap of 3. The client named the function; it never sent or hashed any code.

## FCALL_RO

`FCALL_RO` calls a function that must not write. It runs only functions registered with the `no-writes` flag, so it can be sent to replicas and allowed to read-only users:

```console runnable
$ redis-cli FCALL_RO peek 1 tries
"3"

$ redis-cli FCALL_RO incr_capped 1 tries 3
(error) ERR Can not execute a script with write flag using *_ro command.
```

`incr_capped` was refused before it ran, because it is not declared read-only, whatever it would actually have done.

## Shared code

Functions in one library share its local helpers, which scripts cannot do. A library for a rate limiter that validates its arguments once:

```console runnable
$ printf '#!lua name=limits\n'"local function limit_of(args)\n  local n = tonumber(args[1])\n  if not n or n < 1 then error('LIMIT must be a positive number') end\n  return n\nend\nlocal function hit(keys, args)\n  local limit = limit_of(args)\n  local n = redis.call('INCR', keys[1])\n  if n == 1 then redis.call('EXPIRE', keys[1], 60) end\n  return n <= limit and 1 or 0\nend\nlocal function left(keys, args)\n  local limit = limit_of(args)\n  return math.max(0, limit - tonumber(redis.call('GET', keys[1]) or '0'))\nend\nredis.register_function('hit', hit)\nredis.register_function{function_name='left', callback=left, flags={'no-writes'}}\n" > limits.lua; redis-cli FUNCTION LOAD "$(cat limits.lua)"
"limits"

$ redis-cli FCALL hit 1 rl:ana 5; redis-cli FCALL hit 1 rl:ana 5; redis-cli FCALL_RO left 1 rl:ana 5
(integer) 1
(integer) 1
(integer) 3

$ redis-cli FCALL hit 1 rl:ana zero
(error) ERR user_function:4: LIMIT must be a positive number script: hit, on @user_function:4.
```

`error()` in Lua aborts the function with that message; `redis.error_reply` returns an error without aborting the surrounding code. As with scripts, writes made before an error stay.

## The same rules as scripts

A function runs atomically, blocks the server while it runs, uses the same Lua API, sandbox and flags, and its effects, not the call, are replicated. What changes is how the code gets there and how it is named.

```mistakes
- **Calling a function with FCALL_RO that is not flagged no-writes.** It is refused even if it would only read.
- **Passing key names as arguments.** Pass them as keys, as with EVAL.
- **Copying a helper into every function.** Put it in the library as a local function.
```

## Practice

```quiz
id: cf-ro
question: A function only reads, but was registered without flags. What does FCALL_RO do?
options:
  - Runs it
  - text: Refuses it, since it is not declared no-writes
    correct: true
  - Runs it on a replica
  - Runs it without its keys
explain: The flag, not the behaviour, decides.
```

```quiz
id: cf-share
question: How do two functions in one library share a helper?
options:
  - They cannot
  - text: A local function defined in the library
    correct: true
  - A global variable
  - redis.call to each other
explain: Library code is shared by its functions.
```

```task
id: cf-ro-task
title: A read-only function
goal: |
  Load a library named `stock` with two functions: `take`, which decrements the integer key in `KEYS[1]`, and `level`, flagged `no-writes`, which returns its value. Take one from `stock:bolt` (it starts at 10), then write `level`'s reply from `FCALL_RO` to `~/lab/level.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli FUNCTION DELETE stock >/dev/null 2>&1
  redis-cli SET stock:bolt 10 >/dev/null
hints:
  - "`redis.register_function('take', function(keys) return redis.call('DECR', keys[1]) end)`"
  - "`redis.register_function{function_name='level', callback=function(keys) return redis.call('GET', keys[1]) end, flags={'no-writes'}}`"
checks:
  - name: the stock dropped
    run: redis-cli GET stock:bolt
    expect: "9"
  - name: level ran read-only
    run: cat /home/learner/lab/level.txt
    expect: "9"
  - name: take is refused read-only
    run: redis-cli FCALL_RO take 1 stock:bolt 2>&1 | grep -c 'write flag'
    expect: "1"
solution: |
  redis-cli FUNCTION LOAD "$(printf '#!lua name=stock\n'"redis.register_function('take', function(keys) return redis.call('DECR', keys[1]) end)\nredis.register_function{function_name='level', callback=function(keys) return redis.call('GET', keys[1]) end, flags={'no-writes'}}\n")"
  redis-cli FCALL take 1 stock:bolt
  redis-cli FCALL_RO level 1 stock:bolt > ~/lab/level.txt
```
