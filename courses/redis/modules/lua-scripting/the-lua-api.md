---
id: the-lua-api
title: The Lua API
summary: "Use the redis object scripts get: redis.call versus redis.pcall and how errors propagate, redis.error_reply and redis.status_reply, redis.setresp for RESP3 replies, redis.log, redis.sha1hex, redis.acl_check_cmd and REDIS_VERSION; the libraries scripts may use (cjson, cmsgpack, bit, struct) and what the sandbox forbids; script flags in a shebang line; and debugging with redis-cli --ldb and SCRIPT DEBUG."
minutes: 40
objectives:
  - Choose between `redis.call` and `redis.pcall`, and handle errors in a script
  - Return errors and statuses with `redis.error_reply` and `redis.status_reply`
  - Use `redis.setresp`, `redis.log`, `redis.sha1hex`, `redis.acl_check_cmd` and `redis.REDIS_VERSION`
  - Use the bundled libraries, and know what the sandbox forbids
  - Declare script flags such as `no-writes` in a shebang
  - Step through a script with `redis-cli --ldb` and `SCRIPT DEBUG`
sources:
  - title: "Redis Lua API reference"
    url: https://redis.io/docs/latest/develop/programmability/lua-api/
  - title: "Debugging Lua scripts"
    url: https://redis.io/docs/latest/develop/programmability/lua-debugging/
  - title: "SCRIPT DEBUG"
    url: https://redis.io/docs/latest/commands/script-debug/
---

## call and pcall

`redis.call` raises a Lua error when the command fails, which stops the script and returns the error to the client. `redis.pcall` returns the error as a table instead, with an `err` field, so the script can handle it:

```console runnable
$ redis-cli EVAL "redis.call('INCR', KEYS[1]); return 'not reached'" 1 product:1
(error) WRONGTYPE Operation against a key holding the wrong kind of value script: 9d6eb71eb61c969b529dd52f8ae96736eeeb6e51, on @user_script:1.

$ redis-cli EVAL "local r = redis.pcall('INCR', KEYS[1]); if type(r) == 'table' and r.err then return 'caught: ' .. r.err end; return r" 1 product:1
"caught: WRONGTYPE Operation against a key holding the wrong kind of value"
```

A script that fails half way keeps the writes it already made: there is no rollback, as in a transaction. Validate first, write last.

## Replies of your own

`redis.error_reply(message)` returns an error, and `redis.status_reply(message)` a status like `OK`. By convention an error starts with an upper-case code:

```console runnable
$ redis-cli EVAL "return redis.error_reply('LIMIT too many requests')" 0
(error) LIMIT too many requests

$ redis-cli EVAL "return redis.status_reply('QUEUED')" 0
QUEUED
```

## RESP3, log, sha1hex, ACL and version

`redis.setresp(3)` makes `redis.call` return RESP3 types inside the script, maps as Lua tables keyed by field and doubles as numbers, which a client connected with RESP3 then receives as such ([[redis-cli]] showed `-3`):

```console runnable
$ redis-cli -3 EVAL "redis.setresp(3); return redis.call('HGETALL', KEYS[1])" 1 product:1
1# "brand" => "Tyrell"
2# "description" => "A quiet red ergonomic chair from Tyrell, made for everyday use."
3# "name" => "Tyrell quiet ergonomic chair"
4# "category" => "office"
5# "color" => "red"
6# "rating" => "4.0"
7# "stock" => "3"
8# "price" => "891.33"
```

The other helpers:

```console runnable
$ redis-cli EVAL "redis.log(redis.LOG_WARNING, 'hello from a script'); return redis.sha1hex('abc')" 0
"a9993e364706816aba3e25717850c26c9cd0d89d"

$ grep -c 'hello from a script' /var/log/redis/redis-server.log
1

$ redis-cli EVAL "return {redis.REDIS_VERSION, redis.acl_check_cmd('SET', 'k', 'v')}" 0
1) "8.10.3"
2) (integer) 1
```

`redis.log(level, message)` writes to the server log at `LOG_DEBUG`, `LOG_VERBOSE`, `LOG_NOTICE` or `LOG_WARNING`. `redis.sha1hex` hashes a string. `redis.acl_check_cmd` says whether the current user may run a command, so a script can check before acting. `redis.REDIS_VERSION` and `redis.REDIS_VERSION_NUM` give the server's version.

## Libraries and the sandbox

Scripts get the Lua libraries `string`, `table`, `math` and the Redis-bundled `cjson`, `cmsgpack`, `bit` and `struct`. JSON in and out:

```console runnable
$ redis-cli EVAL "local o = cjson.decode(ARGV[1]); o.seen = true; return cjson.encode(o)" 0 '{"name":"Ada"}'
"{\"name\":\"Ada\",\"seen\":true}"
```

The sandbox removes anything that reaches outside Redis or could make a script give different results on a replica: no `os`, no `io`, no file or network access, and global variables cannot be created:

```console runnable
$ redis-cli EVAL "return os.time()" 0
(error) ERR user_script:1: attempt to call field 'time' (a nil value) script: 13dea82ee9da896aebcd10f5e36f4a1eeb839b48, on @user_script:1.

$ redis-cli EVAL "x = 5; return x" 0
(error) ERR user_script:1: Attempt to modify a readonly table script: 42818e3f6cd1efa15dc59c995424f6eafcb95731, on @user_script:1.
```

Use `local` for every variable, and `redis.call('TIME')` for the time.

## Script flags

A first line `#!lua flags=...` declares how a script behaves, and Redis enforces it. `no-writes` makes it read-only, so it can run on replicas and through `EVAL` on a read-only user; `allow-oom` lets it run when memory is full; `allow-stale` on a replica that lost its primary; `no-cluster` refuses cluster mode; `allow-cross-slot-keys` permits keys in different slots:

```console runnable
$ redis-cli EVAL "$(printf '#!lua flags=no-writes\nreturn redis.call(\"SET\", KEYS[1], 1)')" 1 counter
(error) ERR Write commands are not allowed from read-only scripts. script: 1d748adfd8765f13cb4213fdc6b380f61023ebe6, on @user_script:2.
```

A script with a shebang and no flags gets the strictest defaults: it may not run when memory is full, and must declare its keys. Without a shebang, old behaviour applies.

## Effects replication

Replicas and the AOF receive the commands a script ran, its **effects**, not the script. A script that reads the clock or a random number therefore gives the same data everywhere. This is why scripts cannot touch the outside world.

## Debugging

`redis-cli --ldb --eval file` starts the Lua debugger: the script stops at each line, and commands such as `step`, `print`, `break` and `continue` drive it. It is interactive, but reads commands from standard input like any `redis-cli` session:

```console runnable
$ printf "local n = redis.call('INCR', KEYS[1])\nif n == 1 then redis.call('EXPIRE', KEYS[1], ARGV[1]) end\nif n > tonumber(ARGV[2]) then return 0 end\nreturn 1\n" > ratelimit.lua

$ printf 'step\nprint\nstep\ncontinue\n' | timeout 10 redis-cli --ldb --eval ratelimit.lua rl:dbg , 60 3
Lua debugging session started, please use:
quit    -- End the session.
restart -- Restart the script in debug mode again.
help    -- Show Lua script debugging commands.

* Stopped at 1, stop reason = step over
-> 1   local n = redis.call('INCR', KEYS[1])
<redis> INCR rl:dbg
<reply> 1
* Stopped at 2, stop reason = step over
-> 2   if n == 1 then redis.call('EXPIRE', KEYS[1], ARGV[1]) end
<value> n = 1
<redis> EXPIRE rl:dbg 60
<reply> 1
* Stopped at 3, stop reason = step over
-> 3   if n > tonumber(ARGV[2]) then return 0 end

(integer) 1

(Lua debugging session ended -- dataset changes rolled back)

$ redis-cli EXISTS rl:dbg
(integer) 0
```

`ratelimit.lua` is the rate limiter from the `EVAL` lesson. The debugger showed each line, each command the script sent and its reply, and the local `n`. By default the session runs in a **fork** of the server, so its writes are rolled back at the end, as `EXISTS` shows; `--ldb-sync-mode` debugs on the real server, blocking it, and keeps the writes. Underneath, `redis-cli` sends `SCRIPT DEBUG YES` (forked) or `SCRIPT DEBUG SYNC` before the script, and `SCRIPT DEBUG NO` turns it off. Never debug on a production server in sync mode.

```mistakes
- **Using redis.call when a failure is expected.** It aborts the script; use pcall and check r.err.
- **Expecting a failed script to roll back.** Writes before the error stay.
- **Assigning a global.** The sandbox forbids it; use local.
- **Calling os.time.** Use redis.call('TIME').
- **Debugging in sync mode on a shared server.** It blocks everyone.
```

## Practice

```quiz
id: la-pcall
question: What does redis.pcall return when the command fails?
options:
  - It raises an error
  - text: A table with an err field
    correct: true
  - 'nil'
  - 'false'
explain: redis.call raises instead.
```

```quiz
id: la-noflag
question: What does flags=no-writes in a script's shebang do?
options:
  - Hides the script
  - text: Makes Redis refuse writes in it, so it may run on replicas
    correct: true
  - Speeds it up
  - Disables logging
explain: Redis enforces declared flags.
```

```quiz
id: la-ldb
question: Debugging with redis-cli --ldb (default mode), what happens to the script's writes?
options:
  - They are kept
  - text: They are rolled back, since the session runs in a fork
    correct: true
  - They go to a replica
  - They are logged only
explain: '--ldb-sync-mode keeps them.'
```

```task
id: la-safe
title: Increment safely
goal: |
  Write a script, run with `EVAL`, that increments the key in `KEYS[1]` and, if the key holds something that cannot be incremented, returns the error reply `BADTYPE not a counter` instead of failing with Redis's own error. Run it on `views` (a counter) and on `product:1` (a hash), writing the second call's output to `~/lab/bad.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli SET views 10 >/dev/null
hints:
  - "`local r = redis.pcall('INCR', KEYS[1]); if type(r) == 'table' and r.err then return redis.error_reply('BADTYPE not a counter') end; return r`"
checks:
  - name: views was incremented
    run: redis-cli GET views
    expect: "11"
  - name: the hash got the custom error
    run: cat /home/learner/lab/bad.txt
    expect: BADTYPE not a counter
solution: |
  redis-cli EVAL "local r = redis.pcall('INCR', KEYS[1]); if type(r) == 'table' and r.err then return redis.error_reply('BADTYPE not a counter') end; return r" 1 views
  redis-cli EVAL "local r = redis.pcall('INCR', KEYS[1]); if type(r) == 'table' and r.err then return redis.error_reply('BADTYPE not a counter') end; return r" 1 product:1 > ~/lab/bad.txt 2>&1
```
