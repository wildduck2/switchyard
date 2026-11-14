---
id: loading-libraries
title: Libraries and FUNCTION LOAD
summary: "Make server-side code part of the database: a function library is Lua with a #!lua name= header that registers named functions with redis.register_function, loaded once with FUNCTION LOAD and kept in the data files, replicated and named, unlike cached scripts. Load, replace and fix libraries, and register functions with flags and descriptions."
minutes: 30
objectives:
  - Explain why functions replace scripts for application code
  - Write a library with a `#!lua name=` header and `redis.register_function`
  - Load it with `FUNCTION LOAD`, and replace it with `REPLACE`
  - Register functions with flags and a description
  - Read the errors a bad library produces
sources:
  - title: "Redis functions"
    url: https://redis.io/docs/latest/develop/programmability/functions-intro/
  - title: "FUNCTION LOAD"
    url: https://redis.io/docs/latest/commands/function-load/
---

## Why functions

Scripts ([[lua-scripting]]) are code the client owns: it sends the text, the server caches it until the next restart, and every client must carry a copy. **Functions** (7.0) make the code part of the database. A **library** of functions is loaded once, by name; it is saved in RDB and AOF files and replicated like data, so it survives restarts and exists on replicas; and clients call its functions by name, without knowing their code or hash. Application logic that lives in Redis belongs in functions; one-off scripts and debugging stay with `EVAL`.

## A library

A library is Lua whose first line names it, `#!lua name=...`. Its body defines functions and registers them with `redis.register_function(name, callback)`. A function receives the key names and the arguments as two tables:

```console runnable
$ printf '#!lua name=counters\n'"\nlocal function incr_capped(keys, args)\n  local n = redis.call('INCR', keys[1])\n  if n > tonumber(args[1]) then\n    redis.call('SET', keys[1], args[1])\n    return tonumber(args[1])\n  end\n  return n\nend\n\nlocal function peek(keys, args)\n  return redis.call('GET', keys[1])\nend\n\nredis.register_function('incr_capped', incr_capped)\nredis.register_function{function_name='peek', callback=peek, flags={'no-writes'}, description='read a counter'}\n" > counters.lua; cat counters.lua
#!lua name=counters

local function incr_capped(keys, args)
  local n = redis.call('INCR', keys[1])
  if n > tonumber(args[1]) then
    redis.call('SET', keys[1], args[1])
    return tonumber(args[1])
  end
  return n
end

local function peek(keys, args)
  return redis.call('GET', keys[1])
end

redis.register_function('incr_capped', incr_capped)
redis.register_function{function_name='peek', callback=peek, flags={'no-writes'}, description='read a counter'}
```

`incr_capped` increments a counter but never past a cap; `peek` reads it. The second registration uses the table form, which adds **flags**, the same as a script's shebang flags (`no-writes`, `allow-oom`, `allow-stale`, `no-cluster`, `allow-cross-slot-keys`), and a description.

## FUNCTION LOAD

`FUNCTION LOAD code` runs the library's top level, which registers its functions, and returns the library's name:

```console runnable
$ redis-cli FUNCTION LOAD "$(cat counters.lua)"
"counters"

$ redis-cli FUNCTION LOAD "$(cat counters.lua)"
(error) ERR Library 'counters' already exists

$ redis-cli FUNCTION LOAD REPLACE "$(cat counters.lua)"
"counters"
```

Loading a name that exists fails; `REPLACE` swaps the whole library atomically, which is how a new version is deployed. A function name must be unique across all libraries.

## Persistence

Functions are part of the dataset. `DEBUG RELOAD` saves the dataset to the RDB file and loads it back, as a restart would:

```console runnable
$ redis-cli DEBUG RELOAD
OK

$ redis-cli FCALL incr_capped 1 visits 100
(integer) 1
```

The library came back from the file. A replica receives `FUNCTION LOAD` like any write, so its functions match the primary's.

## Errors in a library

The top level of a library runs only to register functions, in a restricted environment: it cannot call Redis commands, and it must register at least one function:

```console runnable
$ redis-cli FUNCTION LOAD "$(printf '#!lua name=bad\n'"redis.call('SET', 'x', 1)")"
(error) ERR Error registering functions: ERR user_function:2: Script attempted to access nonexistent global variable 'call'

$ redis-cli FUNCTION LOAD "$(printf '#!lua name=empty\n'"local x = 1")"
(error) ERR No functions registered
```

Commands run only inside a registered function, when it is called. Keep the library's top level to definitions and registrations. The `FUNCTION` command's other subcommands manage what is loaded, in this module's last lesson.

```mistakes
- **Loading without a #!lua name= line.** The library needs a name.
- **Calling Redis commands at a library's top level.** Only registered functions may run commands.
- **Reloading a library without REPLACE.** It fails while the name exists.
- **Giving two libraries the same function name.** Function names are global.
```

## Practice

```quiz
id: ll-why
question: What do functions have that cached scripts do not?
options:
  - Atomicity
  - text: They are saved with the data, replicated, and called by name
    correct: true
  - Access to KEYS
  - Lua
explain: The script cache is lost on restart and per server.
```

```quiz
id: ll-replace
question: How do you deploy a new version of the library inventory?
options:
  - FUNCTION DELETE then FUNCTION LOAD
  - text: FUNCTION LOAD REPLACE with the new code
    correct: true
  - SCRIPT LOAD
  - FUNCTION RESTORE
explain: REPLACE swaps it atomically.
```

```task
id: ll-greet
title: A first library
goal: |
  Load a library named `greet` with one function, `hello`, that returns the string `hello, ` followed by its first argument. Calling `FCALL hello 0 Ada` must return `hello, Ada`.
setup: redis-cli FUNCTION DELETE greet >/dev/null 2>&1
hints:
  - "`redis-cli FUNCTION LOAD \"$(printf '#!lua name=greet\\n'\"redis.register_function('hello', function(keys, args) return 'hello, ' .. args[1] end)\")\"`"
checks:
  - name: hello greets
    run: redis-cli FCALL hello 0 Ada
    expect: hello, Ada
  - name: the library is named greet
    run: redis-cli FUNCTION LIST LIBRARYNAME greet | sed -n 2p
    expect: greet
solution: |
  redis-cli FUNCTION LOAD "$(printf '#!lua name=greet\n'"redis.register_function('hello', function(keys, args) return 'hello, ' .. args[1] end)")"
```
