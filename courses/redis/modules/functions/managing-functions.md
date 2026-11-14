---
id: managing-functions
title: Managing functions
summary: "Look after the functions on a server: list libraries and their code with FUNCTION LIST, watch a running function with FUNCTION STATS and stop it with FUNCTION KILL, delete a library with FUNCTION DELETE or all of them with FUNCTION FLUSH, and copy every library to another server with FUNCTION DUMP and FUNCTION RESTORE and its APPEND, REPLACE and FLUSH policies."
minutes: 30
objectives:
  - List libraries, functions, flags and code with `FUNCTION LIST`
  - Watch a running function with `FUNCTION STATS`, and stop it with `FUNCTION KILL`
  - Remove libraries with `FUNCTION DELETE` and `FUNCTION FLUSH`
  - Copy libraries between servers with `FUNCTION DUMP` and `FUNCTION RESTORE`
sources:
  - title: "FUNCTION LIST"
    url: https://redis.io/docs/latest/commands/function-list/
  - title: "FUNCTION DUMP"
    url: https://redis.io/docs/latest/commands/function-dump/
  - title: "FUNCTION RESTORE"
    url: https://redis.io/docs/latest/commands/function-restore/
  - title: "FUNCTION KILL"
    url: https://redis.io/docs/latest/commands/function-kill/
---

## Setup

Two libraries:

```console runnable
$ redis-cli FUNCTION LOAD "$(printf '#!lua name=counters\n'"redis.register_function('bump', function(keys) return redis.call('INCR', keys[1]) end)\nredis.register_function{function_name='peek', callback=function(keys) return redis.call('GET', keys[1]) end, flags={'no-writes'}, description='read a counter'}\n")"
"counters"

$ redis-cli FUNCTION LOAD "$(printf '#!lua name=greet\n'"redis.register_function('hello', function(keys, args) return 'hello, ' .. args[1] end)\n")"
"greet"
```

## FUNCTION LIST

`FUNCTION LIST [LIBRARYNAME pattern] [WITHCODE]` lists libraries with their functions, descriptions and flags. The pattern is a glob, and `WITHCODE` adds each library's source:

```console runnable
$ redis-cli FUNCTION LIST LIBRARYNAME 'count*'
1) 1) "library_name"
   2) "counters"
   3) "engine"
   4) "LUA"
   5) "functions"
   6) 1) 1) "name"
         2) "peek"
         3) "description"
         4) "read a counter"
         5) "flags"
         6) 1) no-writes
      2) 1) "name"
         2) "bump"
         3) "description"
         4) (nil)
         5) "flags"
         6) (empty array)

$ redis-cli --raw FUNCTION LIST LIBRARYNAME greet WITHCODE | tail -1
redis.register_function('hello', function(keys, args) return 'hello, ' .. args[1] end)
```

`WITHCODE` is how you recover the source of what a server runs, when the copy in version control is in doubt.

## FUNCTION STATS and FUNCTION KILL

`FUNCTION STATS` shows the function running now, if any, with how long it has run, and counts the libraries and functions. A runaway function blocks the server as a script does; `FUNCTION KILL` stops it if it has not written, like `SCRIPT KILL` ([[lua-scripting]]):

```console runnable
$ redis-cli CONFIG SET busy-reply-threshold 500
OK

$ redis-cli FUNCTION LOAD "$(printf '#!lua name=spin\n'"redis.register_function('spin', function() local i = 0 while true do i = i + 1 end end)\n")"
"spin"

$ (redis-cli FCALL spin 0 > spin.out 2>&1 &); sleep 0.8; redis-cli FUNCTION STATS
1) "running_script"
2) 1) "name"
   2) "spin"
   3) "command"
   4) 1) "FCALL"
      2) "spin"
      3) "0"
   5) "duration_ms"
   6) (integer) 817
3) "engines"
4) 1) "LUA"
   2) 1) "libraries_count"
      2) (integer) 3
      3) "functions_count"
      4) (integer) 4

$ redis-cli FUNCTION KILL; sleep 0.2; redis-cli PING; cat spin.out
OK
PONG
ERR Script killed by user with SCRIPT KILL... script: spin, on @user_function:2.

$ redis-cli CONFIG SET busy-reply-threshold 5000
OK
```

`FUNCTION STATS` answered while the function was running: like `FUNCTION KILL`, it is one of the few commands accepted while the server is busy.

## FUNCTION DELETE and FUNCTION FLUSH

`FUNCTION DELETE library` removes one library and its functions; `FUNCTION FLUSH [ASYNC|SYNC]` removes all of them:

```console runnable
$ redis-cli FUNCTION DELETE spin
OK

$ redis-cli FUNCTION DELETE spin
(error) ERR Library not found
```

## FUNCTION DUMP and FUNCTION RESTORE

`FUNCTION DUMP` returns every library as one binary payload, and `FUNCTION RESTORE payload [APPEND|REPLACE|FLUSH]` loads it, on the same or another server. The payload is binary, so it is passed the same way as `BF.SCANDUMP` chunks in [[probabilistic]]: printed quoted with `--no-raw`, and read back by `redis-cli` from standard input:

```console runnable
$ d=$(redis-cli --no-raw FUNCTION DUMP); echo "${#d} characters"
468 characters

$ redis-cli FUNCTION FLUSH
OK

$ printf 'FUNCTION RESTORE %s\n' "$d" | redis-cli
OK

$ redis-cli FCALL hello 0 again
"hello, again"

$ printf 'FUNCTION RESTORE %s\n' "$d" | redis-cli
(error) ERR Library greet already exists

$ printf 'FUNCTION RESTORE %s REPLACE\n' "$d" | redis-cli
OK
```

The policy says what to do with libraries that already exist: `APPEND`, the default, fails on a clash; `REPLACE` overwrites clashing libraries and keeps the rest; `FLUSH` deletes every library first. Dumping from one server and restoring on another is how to ship functions to a new environment.

```mistakes
- **Matching FUNCTION LIST LIBRARYNAME with a plain word.** It is a glob; use 'name*'.
- **Restoring with the default policy over existing libraries.** It fails on the first clash; choose REPLACE or FLUSH.
- **Keeping the only copy of a library on the server.** Keep the source in version control; WITHCODE is the fallback.
- **Expecting FUNCTION KILL to stop a function that wrote.** Like scripts, it is UNKILLABLE.
```

## Practice

```quiz
id: mf-policy
question: FUNCTION RESTORE with the default policy finds a library of the same name. What happens?
options:
  - It is replaced
  - text: The restore fails
    correct: true
  - Both are kept
  - All libraries are flushed
explain: The default is APPEND.
```

```quiz
id: mf-busy
question: Which commands work while a function is running long?
options:
  - Any read
  - text: FUNCTION STATS and FUNCTION KILL (and SHUTDOWN NOSAVE)
    correct: true
  - Only PING
  - None
explain: The server is busy with the function.
```

```task
id: mf-copy
title: Copy the libraries
goal: |
  Two libraries are loaded. Save every library's dump, as `redis-cli --no-raw FUNCTION DUMP` prints it, to `~/lab/functions.dump`. Then delete all libraries, and restore them from the file.
setup: |
  mkdir -p /home/learner/lab
  redis-cli FUNCTION FLUSH >/dev/null
  redis-cli FUNCTION LOAD "$(printf '#!lua name=one\n'"redis.register_function('f1', function() return 1 end)\n")" >/dev/null
  redis-cli FUNCTION LOAD "$(printf '#!lua name=two\n'"redis.register_function('f2', function() return 2 end)\n")" >/dev/null
hints:
  - "`redis-cli --no-raw FUNCTION DUMP > ~/lab/functions.dump`"
  - "`printf 'FUNCTION RESTORE %s\\n' \"$(cat ~/lab/functions.dump)\" | redis-cli`"
checks:
  - name: the dump was saved
    run: head -c 1 /home/learner/lab/functions.dump
    expect: '"'
  - name: both functions work
    run: echo "$(redis-cli FCALL f1 0) $(redis-cli FCALL f2 0)"
    expect: "1 2"
solution: |
  redis-cli --no-raw FUNCTION DUMP > ~/lab/functions.dump
  redis-cli FUNCTION FLUSH
  printf 'FUNCTION RESTORE %s\n' "$(cat ~/lab/functions.dump)" | redis-cli
```
