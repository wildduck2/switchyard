---
id: modules
title: Modules
summary: "Modules are shared libraries that add commands and data types to Redis: search, JSON, time series and probabilistic structures ship as modules. List them, load one into a bare server with MODULE LOAD and MODULE LOADEX, pass it arguments and configs, see why it can't be unloaded, and see how enable-module-command guards MODULE LOAD. Then read how a module is written: the C API, native data types, and blocking commands."
minutes: 35
objectives:
  - List a server's modules, and load one at startup with loadmodule or at runtime with MODULE LOAD
  - Pass a module arguments and configs with MODULE LOADEX, and read its configs with CONFIG GET
  - Explain why MODULE UNLOAD refuses modules with data types, and why MODULE LOAD is local by default
  - 'Describe what the modules API offers: commands, native data types, and blocking operations'
sources:
  - title: "Redis modules API"
    url: https://redis.io/docs/latest/develop/reference/modules/
  - title: "Modules API reference"
    url: https://redis.io/docs/latest/develop/reference/modules/modules-api-ref/
  - title: "Modules native types"
    url: https://redis.io/docs/latest/develop/reference/modules/modules-native-types/
  - title: "Blocking commands in modules"
    url: https://redis.io/docs/latest/develop/reference/modules/modules-blocking-ops/
  - title: "MODULE LOADEX"
    url: https://redis.io/docs/latest/commands/module-loadex/
---

## The modules a server runs

A **module** is a shared library, a `.so` file, that the server loads into its own process. It adds commands, data types, configs and more, written in C, or any language that compiles to a C-compatible library, Rust among them. Search, JSON, time series and the probabilistic structures of earlier modules of this course are modules, shipped with Redis 8. `MODULE LIST` names the loaded ones:

```console runnable
$ rlab stop

$ rlab server 6400
server 6400

$ redis-cli -p 6400 MODULE LIST | paste - - | grep -E '^(name|path)'
name	vectorset
path	
name	search
path	/usr/lib/redis/modules/redisearch.so
name	bf
path	/usr/lib/redis/modules/redisbloom.so
name	ReJSON
path	/usr/lib/redis/modules/rejson.so
name	timeseries
path	/usr/lib/redis/modules/redistimeseries.so

$ grep '^loadmodule' /etc/redis/redis.conf
loadmodule /usr/lib/redis/modules/redisbloom.so
loadmodule /usr/lib/redis/modules/redisearch.so
loadmodule /usr/lib/redis/modules/rejson.so
loadmodule /usr/lib/redis/modules/redistimeseries.so
```

The course's server loads them with `loadmodule` lines in `redis.conf`, and `rlab` passes the same to its servers. `vectorset`, with no path, is built into the server: vector sets, from Redis 8.0, are a module compiled in. The modules' versions read like `81001`, version 8.10.1.

## Loading a module

Start a bare server, with no modules, and load the time series module into it while it runs. `MODULE LOAD` is refused unless `enable-module-command` allows it, and its default is `no`, since a loaded module runs any code the file contains, with the server's rights:

```console runnable
$ mkdir -p /var/lib/rlab/6401

$ redis-server --port 6401 --daemonize yes --dir /var/lib/rlab/6401 --pidfile /var/lib/rlab/6401/pid --logfile /var/lib/rlab/6401/log --save ''

$ for i in $(seq 50); do [ "$(redis-cli -p 6401 PING 2>/dev/null)" = PONG ] && break; sleep 0.1; done

$ redis-cli -p 6401 MODULE LOAD /usr/lib/redis/modules/redistimeseries.so
(error) ERR MODULE command not allowed. If the enable-module-command option is set to "local", you can run it from a local connection, otherwise you need to set this option in the configuration file, and then restart the server.

$ redis-cli -p 6401 SHUTDOWN NOSAVE
```

`local` allows it from this machine, `yes` from anywhere. Start the server again with `--enable-module-command local`:

```console runnable
$ redis-server --port 6401 --daemonize yes --dir /var/lib/rlab/6401 --pidfile /var/lib/rlab/6401/pid --logfile /var/lib/rlab/6401/log --save '' --enable-module-command local

$ for i in $(seq 50); do [ "$(redis-cli -p 6401 PING 2>/dev/null)" = PONG ] && break; sleep 0.1; done

$ redis-cli -p 6401 TS.CREATE temps
(error) ERR unknown command 'TS.CREATE', with args beginning with: 'temps' 

$ redis-cli -p 6401 MODULE LOAD /usr/lib/redis/modules/redistimeseries.so
OK

$ redis-cli -p 6401 TS.CREATE temps
OK

$ redis-cli -p 6401 MODULE LIST | paste - - | grep -E '^(name|path)'
name	vectorset
path	
name	timeseries
path	/usr/lib/redis/modules/redistimeseries.so
```

Before the load, `TS.CREATE` was an unknown command. The module registered its commands, and its data type, as it loaded.

## Arguments and configs

A module takes arguments after its path, on a `loadmodule` line or in `MODULE LOAD`. Since Redis 7.0, modules can also declare **configs**, which work like the server's own: `CONFIG GET` and `CONFIG SET` reach them, and `MODULE LOADEX` sets them as the module loads. Load the Bloom filter module with an argument:

```console runnable
$ redis-cli -p 6401 MODULE LOAD /usr/lib/redis/modules/redisbloom.so ERROR_RATE 0.001
OK

$ redis-cli -p 6401 CONFIG GET bf-error-rate
1) "bf-error-rate"
2) "0.001"

$ redis-cli -p 6401 CONFIG GET ts-retention-policy
1) "ts-retention-policy"
2) "0"
```

The argument `ERROR_RATE` became the config `bf-error-rate`. The [[probabilistic]] and [[time-series]] modules used these defaults, and the [[search-features]] module the query engine's `search-*` configs.

## MODULE UNLOAD

`MODULE UNLOAD` takes a module's name, not its path:

```console runnable
$ redis-cli -p 6401 MODULE UNLOAD timeseries
(error) ERR Error unloading module: the module exports one or more module-side data types, can't unload
```

A module that defines data types can never be unloaded: keys of those types, or an RDB file to load later, would refer to code that's gone. All four of the modules that ship with Redis define types, so they stay until the server stops. To change a module's arguments, restart the server; to change its configs, use `CONFIG SET`, or `MODULE LOADEX` in a fresh server:

```console runnable
$ redis-cli -p 6401 SHUTDOWN NOSAVE

$ redis-server --port 6401 --daemonize yes --dir /var/lib/rlab/6401 --pidfile /var/lib/rlab/6401/pid --logfile /var/lib/rlab/6401/log --save '' --enable-module-command local

$ for i in $(seq 50); do [ "$(redis-cli -p 6401 PING 2>/dev/null)" = PONG ] && break; sleep 0.1; done

$ redis-cli -p 6401 MODULE LOADEX /usr/lib/redis/modules/redistimeseries.so CONFIG ts-retention-policy 86400000
OK

$ redis-cli -p 6401 TS.CREATE temps
OK

$ redis-cli -p 6401 TS.INFO temps | grep -A1 retentionTime
retentionTime
86400000

$ redis-cli -p 6401 MODULE LOAD /nowhere.so
(error) ERR Error loading the extension. Please check the server logs.

$ grep 'nowhere' /var/lib/rlab/6401/log | cut -d ' ' -f 5-
01:19:26.865 # Module /nowhere.so failed to load: /nowhere.so: cannot open shared object file: No such file or directory

$ rlab stop
```

`CONFIG name value` pairs come before `ARGS` in `LOADEX`, and new series got a one-day retention. A failed load only answers `Error loading the extension`; the log has the reason.

## Writing a module

A module is a C library with a function called `RedisModule_OnLoad`, which the server calls as it loads the file. Through the **modules API**, a header file of a few hundred functions, the module:

- registers commands, with `RedisModule_CreateCommand`, giving each its flags and which arguments are keys, so ACLs and cluster routing work for it as for built-in commands.
- reads and writes keys of every type, replies to clients, calls other commands with `RedisModule_Call`, and replicates its writes.
- defines **native data types**, with `RedisModule_CreateDataType`: a name of exactly nine characters, and callbacks to save a value to RDB, load it back, rewrite it to the AOF, report its memory and free it. That's how `TSDB-TYPE` and `MBbloom--` keys persist.
- defines **blocking commands**, with `RedisModule_BlockClient`: the command returns without a reply, work happens in a thread or until a key changes, and the module then unblocks the client with its reply, as `BLPOP` does inside the server.
- adds configs, ACL categories, notifications on keyspace events, timers, and its own `INFO` sections.

A module runs inside the server, so a bug in it can crash the server or corrupt data: load only modules you trust.

```quiz
id: md-what
question: "What is a Redis module?"
options:
  - "A Lua script"
  - text: "A shared library the server loads into its own process, adding commands, data types and configs"
    correct: true
  - "A separate server"
  - "A client library"
explain: "Search, JSON, time series and the probabilistic structures ship as modules."
```

```quiz
id: md-local
question: "Why is enable-module-command no by default?"
options:
  - "Modules are slow"
  - text: "A loaded module runs any code its file contains, with the server's rights"
    correct: true
  - "MODULE LIST leaks paths"
  - "To save memory"
explain: "local allows MODULE from this machine."
```

```quiz
id: md-unload
question: "Why does MODULE UNLOAD timeseries fail?"
options:
  - "The name is wrong"
  - text: "The module defines data types, and keys or RDB files of those types would refer to code that's gone"
    correct: true
  - "Unloading needs a restart"
  - "Only replicas can unload"
explain: "Every module that ships with Redis defines types."
```

```quiz
id: md-loadex
question: "What does MODULE LOADEX add over MODULE LOAD?"
options:
  - "It loads several modules"
  - text: "It sets the module's configs, with CONFIG name value pairs, as it loads"
    correct: true
  - "It unloads first"
  - "It loads from a URL"
explain: "Arguments follow ARGS."
```

```quiz
id: md-native-type
question: "What must a module's native data type provide?"
options:
  - "A Lua script"
  - text: "A nine-character name, and callbacks to save it to RDB, load it, rewrite it to AOF, report its memory and free it"
    correct: true
  - "A JSON schema"
  - "Nothing: the server handles it"
explain: "That's how time series and Bloom filter keys persist."
```

```quiz
id: md-blocking
question: "How does a module command block a client, as BLPOP does?"
options:
  - "It sleeps"
  - text: "RedisModule_BlockClient: it returns without a reply, and unblocks the client with its reply later"
    correct: true
  - "It can't"
  - "It runs in a transaction"
explain: "The work can happen in a thread, or wait for a key to change."
```

```task
id: md-load
title: Load a module
goal: |
  A server runs on 6401 with no modules, and allows `MODULE` from this machine. Load the JSON module, `/usr/lib/redis/modules/rejson.so`, into it without restarting it, and set the key `cfg` to the JSON document `{"debug":true}`.
setup: |
  rlab stop > /dev/null 2>&1
  mkdir -p /var/lib/rlab/6401
  redis-server --port 6401 --daemonize yes --dir /var/lib/rlab/6401 --pidfile /var/lib/rlab/6401/pid --logfile /var/lib/rlab/6401/log --save '' --enable-module-command local
  i=0; until [ "$(redis-cli -p 6401 PING 2>/dev/null)" = PONG ] || [ $i -ge 50 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`MODULE LOAD <path>`."
  - "`JSON.SET cfg $ '{\"debug\":true}'`."
checks:
  - name: the module is loaded and the document set
    run: "echo \"$(redis-cli -p 6401 MODULE LIST | grep -c -x ReJSON) $(redis-cli -p 6401 JSON.GET cfg)\""
    expect: '1 {"debug":true}'
solution: |
  redis-cli -p 6401 MODULE LOAD /usr/lib/redis/modules/rejson.so
  redis-cli -p 6401 JSON.SET cfg '$' '{"debug":true}'
```
