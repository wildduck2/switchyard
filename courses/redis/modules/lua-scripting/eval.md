---
id: eval
title: EVAL, KEYS and ARGV
summary: "Run Lua inside Redis with EVAL: a script reads and writes atomically, with no other command in between, and turns read-check-write into one round trip. Pass key names in KEYS and values in ARGV, call commands with redis.call, learn how Lua values convert to replies, keep scripts in files with redis-cli --eval, and run read-only scripts with EVAL_RO and EVALSHA_RO."
minutes: 35
objectives:
  - Explain why a script is atomic, and what that buys over WATCH
  - Run a script with `EVAL`, passing names in `KEYS` and values in `ARGV`
  - Call commands with `redis.call`, and convert between Lua values and replies
  - Run a script from a file with `redis-cli --eval`
  - Run read-only scripts with `EVAL_RO` and `EVALSHA_RO`, and know where they may run
sources:
  - title: "Programmability"
    url: https://redis.io/docs/latest/develop/programmability/
  - title: "Scripting with Lua"
    url: https://redis.io/docs/latest/develop/programmability/eval-intro/
  - title: "EVAL"
    url: https://redis.io/docs/latest/commands/eval/
  - title: "EVAL_RO"
    url: https://redis.io/docs/latest/commands/eval_ro/
---

## Logic next to the data

[[transactions]] made read-then-write safe with `WATCH`, at the cost of retries. A **script** moves the logic into Redis: Redis runs the whole script without running any other command in between, so it can read a value, decide, and write, atomically and in one round trip. Redis embeds Lua 5.1 for this.

`EVAL script numkeys key... arg...` runs a script. The keys the script touches are passed by name after `numkeys`, and arrive in the Lua table `KEYS`; other values arrive in `ARGV`. Lua tables count from 1:

```console runnable
$ redis-cli EVAL "return 'hello from Lua'" 0
"hello from Lua"

$ redis-cli EVAL "return redis.call('INCRBY', KEYS[1], ARGV[1])" 1 counter 5
(integer) 5
```

`redis.call(command, args...)` runs a Redis command and returns its reply as a Lua value.

## Why KEYS and ARGV

The script could build key names itself, but passing them in `KEYS` lets Redis know which keys a script touches before it runs. A cluster routes the script by them and refuses it if they live on different nodes; ACLs check them; and the script stays reusable with any keys. Pass every key name in `KEYS`, and only values in `ARGV`.

## A script with a decision

The withdrawal from the last module, as one atomic script:

```console runnable
$ redis-cli SET balance 100
OK

$ redis-cli EVAL "local b = tonumber(redis.call('GET', KEYS[1])); if b < tonumber(ARGV[1]) then return redis.error_reply('INSUFFICIENT funds') end; return redis.call('DECRBY', KEYS[1], ARGV[1])" 1 balance 30
(integer) 70

$ redis-cli EVAL "local b = tonumber(redis.call('GET', KEYS[1])); if b < tonumber(ARGV[1]) then return redis.error_reply('INSUFFICIENT funds') end; return redis.call('DECRBY', KEYS[1], ARGV[1])" 1 balance 300
(error) INSUFFICIENT funds
```

No other client can change the balance between the `GET` and the `DECRBY`, so there is nothing to watch and nothing to retry. Arguments arrive as strings; `tonumber` converts them.

## Lua values and replies

A script's return value becomes a reply:

```console runnable
$ redis-cli EVAL "return {1, 2.9, 'three', true, false, 5}" 0
1) (integer) 1
2) (integer) 2
3) "three"
4) (integer) 1
5) (nil)
6) (integer) 5

$ redis-cli EVAL "return {1, 2, nil, 4}" 0
1) (integer) 1
2) (integer) 2

$ redis-cli EVAL "return tostring(3.99)" 0
"3.99"
```

- A Lua number becomes an **integer**, truncated: 2.9 became 2. Return a float as a string.
- `true` becomes 1 and `false` becomes nil.
- A table becomes an array, which stops at the first `nil`, as the second script shows.
- A table with an `ok` field is a status reply and one with `err` an error.

In the other direction, a nil reply from Redis, such as `GET` on a missing key, arrives in Lua as `false`, not `nil`:

```console runnable
$ redis-cli EVAL "local v = redis.call('GET', 'nosuch'); return type(v)" 0
"boolean"
```

## Scripts in files

Long scripts belong in files. `redis-cli --eval file key... , arg...` reads one, with a comma between keys and arguments:

```console runnable
$ printf "local n = redis.call('INCR', KEYS[1])\nif n == 1 then redis.call('EXPIRE', KEYS[1], ARGV[1]) end\nif n > tonumber(ARGV[2]) then return 0 end\nreturn 1\n" > ratelimit.lua; cat ratelimit.lua
local n = redis.call('INCR', KEYS[1])
if n == 1 then redis.call('EXPIRE', KEYS[1], ARGV[1]) end
if n > tonumber(ARGV[2]) then return 0 end
return 1

$ for i in 1 2 3 4; do redis-cli --eval ratelimit.lua rl:ana , 60 3; done
(integer) 1
(integer) 1
(integer) 1
(integer) 0
```

A rate limiter: three requests a minute per key, the fourth refused, with the counter and its expiry set atomically. The spaces around the comma matter.

## Read-only scripts

`EVAL_RO` runs a script that may only read. A write inside it is refused, which makes it safe to send to a replica or to a user allowed only to read:

```console runnable
$ redis-cli EVAL_RO "return redis.call('GET', KEYS[1])" 1 counter
"5"

$ redis-cli EVAL_RO "return redis.call('SET', KEYS[1], 1)" 1 counter
(error) ERR Write commands are not allowed from read-only scripts. script: 897afd4d23ee70efe0ede1685c1c94834429da77, on @user_script:1.
```

A script can also be run by its hash with `EVALSHA`, once it is in the script cache, which the next lesson introduces; `EVALSHA_RO` is the read-only form. Scripts can also declare themselves read-only with a flag, in the Lua API lesson.

```mistakes
- **Building key names inside the script.** Pass them in KEYS so a cluster and ACLs can see them.
- **Returning a float.** It is truncated to an integer; return tostring(x).
- **Returning a table with a nil in the middle.** The array stops there.
- **Testing a missing value with == nil.** A nil reply arrives as false.
- **Forgetting the spaces around the comma in --eval.** key , arg, not key,arg.
```

## Practice

```quiz
id: ev-atomic
question: What does running logic in a script give over WATCH and MULTI?
options:
  - Rollback
  - text: The read, the decision and the write run atomically in one round trip, with no retries
    correct: true
  - Parallel execution
  - Persistence
explain: No other command runs while the script does.
```

```quiz
id: ev-float
question: A script returns 7.8. What does the client receive?
options:
  - '"7.8"'
  - text: '(integer) 7'
    correct: true
  - '(integer) 8'
  - An error
explain: Numbers become integers, truncated.
```

```quiz
id: ev-keys
question: Why pass key names in KEYS rather than ARGV?
options:
  - ARGV cannot hold strings
  - text: So Redis knows which keys the script touches, for clusters and ACLs
    correct: true
  - KEYS are faster
  - It does not matter
explain: Values go in ARGV.
```

```task
id: ev-maxset
title: Set if larger
goal: |
  Write a script, run with `EVAL`, that sets the key in `KEYS[1]` to the number in `ARGV[1]` only if the key is missing or holds a smaller number, and returns the key's value afterwards. Use it to offer 50 and then 30 to `highscore`, which starts at 40.
setup: redis-cli SET highscore 40 >/dev/null
hints:
  - "`local cur = tonumber(redis.call('GET', KEYS[1]) or '-inf')`"
  - "`if tonumber(ARGV[1]) > cur then redis.call('SET', KEYS[1], ARGV[1]) end; return redis.call('GET', KEYS[1])`"
checks:
  - name: highscore is 50
    run: redis-cli GET highscore
    expect: "50"
solution: |
  redis-cli EVAL "local cur = tonumber(redis.call('GET', KEYS[1]) or '-inf'); if tonumber(ARGV[1]) > cur then redis.call('SET', KEYS[1], ARGV[1]) end; return redis.call('GET', KEYS[1])" 1 highscore 50
  redis-cli EVAL "local cur = tonumber(redis.call('GET', KEYS[1]) or '-inf'); if tonumber(ARGV[1]) > cur then redis.call('SET', KEYS[1], ARGV[1]) end; return redis.call('GET', KEYS[1])" 1 highscore 30
```

```task
id: ev-file
title: A script in a file
goal: |
  Write `~/lab/swap.lua`, a script that swaps the values of the two string keys it is given, and run it with `redis-cli --eval` on `left` and `right`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli SET left L >/dev/null
  redis-cli SET right R >/dev/null
hints:
  - "`local a = redis.call('GET', KEYS[1]); local b = redis.call('GET', KEYS[2]); redis.call('SET', KEYS[1], b); redis.call('SET', KEYS[2], a)`"
  - "`redis-cli --eval ~/lab/swap.lua left right`"
checks:
  - name: the values are swapped
    run: redis-cli MGET left right | tr '\n' ' '
    expect: "R L "
  - name: swap.lua exists
    run: grep -c KEYS /home/learner/lab/swap.lua | awk '$1 > 0 {print "yes"}'
    expect: "yes"
solution: |
  printf "local a = redis.call('GET', KEYS[1])\nlocal b = redis.call('GET', KEYS[2])\nredis.call('SET', KEYS[1], b)\nredis.call('SET', KEYS[2], a)\nreturn 'OK'\n" > ~/lab/swap.lua
  redis-cli --eval ~/lab/swap.lua left right
```
