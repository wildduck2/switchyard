---
id: reading-a-command-page
title: Reading a command page
summary: "Every Redis command has a page with its syntax, complexity, ACL categories, the version that added it and its replies. Read one the way a senior user does, get the same facts from the server with COMMAND DOCS and COMMAND INFO, and ask any container command for its subcommands with HELP."
minutes: 35
objectives:
  - 'Read a command''s syntax line: required and optional arguments, choices and repeats'
  - Find a command's complexity, ACL categories, flags and `since` on its page and in `COMMAND DOCS`
  - Read `COMMAND INFO`'s arity, flags, first and last key and key specs
  - Read the command tips that tell a cluster client how to route a command
  - List any container command's subcommands with its `HELP` subcommand
sources:
  - title: "Redis reference"
    url: https://redis.io/docs/latest/develop/reference/
  - title: "Redis command arguments"
    url: https://redis.io/docs/latest/develop/reference/command-arguments/
  - title: "Redis command tips"
    url: https://redis.io/docs/latest/develop/reference/command-tips/
  - title: "Command key specifications"
    url: https://redis.io/docs/latest/develop/reference/key-specs/
  - title: "Using commands"
    url: https://redis.io/docs/latest/develop/using-commands/
  - title: "COMMAND DOCS"
    url: https://redis.io/docs/latest/commands/command-docs/
  - title: "LOLWUT"
    url: https://redis.io/docs/latest/commands/lolwut/
resources:
  - title: "Redis command reference"
    url: https://redis.io/docs/latest/commands/
    kind: reference
    note: "Every command, filterable by group and version."
---

## The parts of a page

Open the page for `SET` in the [command reference](https://redis.io/docs/latest/commands/set/) and you will find the same parts on every page:

- **The syntax line**, such as `SET key value [NX | XX | IFEQ ifeq-value | ...] [GET] [EX seconds | PX milliseconds | ...]`.
- **Available since**: the version that added the command.
- **Time complexity**: how its cost grows, such as O(1) or O(N).
- **ACL categories**: the groups an access rule can allow or deny, such as `@write`, `@string` and `@slow`.
- **The description and examples.**
- **The replies**, for RESP2 and RESP3, which can differ.
- **The history**: which arguments arrived in which version.

The server holds the same facts, so you can read them without a browser, from the version you are actually talking to.

## The syntax line

The docs explain the notation once ([command arguments](https://redis.io/docs/latest/develop/reference/command-arguments/)):

- A plain word such as `key` is a **required argument**.
- `[ ... ]` is **optional**.
- `a | b` inside brackets or braces is a **choice**: one of them.
- `...` after an argument means it **repeats**: `DEL key [key ...]` takes one key or many.
- Uppercase words such as `NX` and `EX` are **tokens** you type as they are. Redis reads them in any case.

`COMMAND DOCS` returns the same structure as data. The `arguments` field lists each argument with its type and flags such as `optional` and `multiple`:

```console runnable
$ redis-cli COMMAND DOCS DEL
1) "del"
2)  1) "summary"
    2) "Deletes one or more keys."
    3) "since"
    4) "1.0.0"
    5) "group"
    6) "generic"
    7) "complexity"
    8) "O(N) where N is the number of keys that will be removed. When a key to remove holds a value other than a string, the individual complexity for this key is O(M) where M is the number of elements in the list, set, sorted set or hash. Removing a single key that holds a string value is O(1)."
    9) "arguments"
   10) 1)  1) "name"
           2) "key"
           3) "type"
           4) "key"
           5) "display_text"
           6) "key"
           7) "key_spec_index"
           8) (integer) 0
           9) "flags"
          10) 1) multiple
```

`DEL` takes one argument, `key`, of type `key`, flagged `multiple`. The `complexity` line says O(N) where N is the number of keys, and for a collection key it costs as much as the collection's size, because each element has to be freed. That last fact is why `UNLINK` exists, which the lazy-freeing module covers.

## COMMAND INFO: what the server does with it

`COMMAND INFO` returns how the server itself treats a command: what it needs to run it and to route it in a cluster.

```console runnable
$ redis-cli COMMAND INFO GET
1)  1) "get"
    2) (integer) 2
    3) 1) readonly
       2) fast
    4) (integer) 1
    5) (integer) 1
    6) (integer) 1
    7) 1) @read
       2) @string
       3) @fast
    8) (empty array)
    9) 1) 1) "flags"
          2) 1) RO
             2) access
          3) "begin_search"
          4) 1) "type"
             2) "index"
             3) "spec"
             4) 1) "index"
                2) (integer) 1
          5) "find_keys"
          6) 1) "type"
             2) "range"
             3) "spec"
             4) 1) "lastkey"
                2) (integer) 0
                3) "keystep"
                4) (integer) 1
                5) "limit"
                6) (integer) 0
   10) (empty array)
```

Its fields, in order:

1. **The name**, `get`.
2. **Arity**, `2`: the command plus one argument. A negative arity such as `-2` means "at least 2", for commands with optional or repeated arguments.
3. **Flags**: `readonly` (it never writes) and `fast` (it runs in constant or log time). Others you will meet are `write`, `denyoom` (refused when memory is full), `noscript`, `loading`, `stale` and `admin`.
4. **First key, last key, step**: `1`, `1`, `1` say the key is the first argument and there is only one. A cluster client uses these to know which node to ask.
5. **ACL categories**: `@read`, `@string`, `@fast`.
6. **Tips**, empty for `GET`.
7. **Key specs**: a richer description of where the keys are and what is done to them, here the flags `RO` (read-only) and `access` (it reads the value), then where the search for the key begins (`index` 1) and how far it goes (`range`, one key).
8. **Subcommands**, empty for `GET`.

Compare a command that writes many keys:

```console runnable
$ redis-cli COMMAND INFO MSET | head -12
mset
-3
write
denyoom
1
-1
2
@write
@string
@slow
request_policy:multi_shard
response_policy:all_succeeded
```

`MSET`'s arity is `-3` (at least a key and a value), its flags are `write` and `denyoom`, and its first key is 1, last key -1 (the end), with a step of 2: every second argument is a key. Its two tips come next, and the next section explains them. Here the output went into `head`, a pipe, so redis-cli printed it raw, one element per line with no numbering: redis-cli formats replies only for a terminal. The [key specs](https://redis.io/docs/latest/develop/reference/key-specs/) page explains the full grammar, which handles commands whose keys a simple first-last-step cannot describe, such as `XREAD` with its `STREAMS` keyword.

## Command tips

Some commands carry **tips** that tell a cluster client what to do with them ([command tips](https://redis.io/docs/latest/develop/reference/command-tips/)):

```console runnable
$ redis-cli COMMAND INFO DBSIZE | tail -6
@read
@fast
request_policy:all_shards
response_policy:agg_sum
```

`DBSIZE` has the tips `request_policy:all_shards` and `response_policy:agg_sum`: in a cluster, the client sends it to every shard and adds the answers. `MSET` above had `request_policy:multi_shard` and `response_policy:all_succeeded`: the client splits its keys by shard, sends each shard its part, and reports success only if every part succeeded. Other tips are `nondeterministic_output` (two calls can give different answers, as `RANDOMKEY` does) and `nondeterministic_output_order` (the same elements, in any order, as `SMEMBERS` gives).

## HELP: the subcommands of a container

Some commands are **containers** for subcommands: `CONFIG GET`, `CLIENT LIST`, `XINFO STREAM`. Every container answers a `HELP` subcommand that lists its subcommands with one line each:

```console runnable
$ redis-cli OBJECT HELP
 1) OBJECT <subcommand> [<arg> [value] [opt] ...]. Subcommands are:
 2) ENCODING <key>
 3)     Return the kind of internal representation used in order to store the value
 4)     associated with a <key>.
 5) FREQ <key>
 6)     Return the access frequency index of the <key>. The returned integer is
 7)     proportional to the logarithm of the recent access frequency of the key.
 8) IDLETIME <key>
 9)     Return the idle time of the <key>, that is the approximated number of
10)     seconds elapsed since the last access to the key.
11) REFCOUNT <key>
12)     Return the number of references of the value associated with the specified
13)     <key>.
14) HELP
15)     Print this help.

$ redis-cli CONFIG HELP | head -8
CONFIG <subcommand> [<arg> [value] [opt] ...]. Subcommands are:
GET <pattern>
    Return parameters matching the glob-like <pattern> and their values.
SET <directive> <value>
    Set the configuration <directive> to <value>.
RESETSTAT
    Reset statistics reported by the INFO command.
REWRITE
```

Each container's HELP is the fastest reference for it from a terminal. This course meets every one of them: `ACL HELP`, `BACKUP HELP`, `CLIENT HELP`, `CLUSTER HELP`, `COMMAND HELP`, `CONFIG HELP`, `FT.CONFIG HELP`, `FUNCTION HELP`, `HOTKEYS HELP`, `LATENCY HELP`, `MEMORY HELP`, `MODULE HELP`, `OBJECT HELP`, `PUBSUB HELP`, `SCRIPT HELP`, `SLOWLOG HELP`, `XGROUP HELP` and `XINFO HELP`. Each one prints in the same shape: the container's name, then each subcommand with its arguments and a line saying what it does.

## Commands as a group

The docs' [using commands](https://redis.io/docs/latest/develop/using-commands/) section collects what holds for all commands: the keyspace, pipelining, transactions and multi-key operations. The [reference](https://redis.io/docs/latest/develop/reference/) section collects the specifications: the protocol, client handling, key specs and the rest. Both are the docs behind lessons later in this course.

`COMMAND COUNT` and `COMMAND LIST` show how many commands this server has, which the observability module returns to. And one command exists only for fun: `LOLWUT` prints a piece of generative art and the version, different in each major release.

```console runnable
$ redis-cli LOLWUT | tail -1
Use: LOLWUT IT for the original Italian output. Redis ver. 8.10.3
```

The art is above that last line, and the line names the version. `LOLWUT VERSION 5` or `6` draws an older release's art instead. Its page calls it a command "that should be run only with the hope of having fun".

```mistakes
- **Reading O(1) as "free".** O(1) means the cost does not grow with the data, not that it is zero. A network round trip costs far more than most O(1) commands.
- **Ignoring the N in O(N).** `DEL` on a key with a million elements frees a million elements before it answers. Check what N is on the page.
- **Reading a negative arity as an error.** `-3` means "three or more", for commands with optional or repeated arguments.
- **Looking for a container's subcommands on its own page.** Each subcommand has a page of its own (`CONFIG GET`, `CONFIG SET`), and `HELP` lists them all from the terminal.
- **Expecting RESP2 and RESP3 replies to match.** Some commands return a map in RESP3 and a flat list in RESP2. The page lists both.
```

## Practice

```quiz
id: cmdpage-arity
question: COMMAND INFO says a command's arity is -4. What does that mean?
options:
  - It takes exactly four arguments after its name
  - It takes at most four words
  - text: It takes at least four words, the command's name included
    correct: true
  - It is a deprecated command
explain: A positive arity is an exact count of words including the name, and a negative one is a minimum.
```

```quiz
id: cmdpage-mset-keys
question: MSET's first key is 1, its last key -1 and its step 2. Which arguments are keys?
options:
  - Only the first
  - text: Every second argument, from the first to the last
    correct: true
  - All of them
  - The last one
explain: 'MSET key value key value: starting at position 1, every second word is a key, up to the end.'
```

```quiz
id: cmdpage-dbsize-tip
question: DBSIZE has the tips request_policy:all_shards and response_policy:agg_sum. What does a cluster client do with it?
options:
  - Sends it to one random shard
  - text: Sends it to every shard and adds up the answers
    correct: true
  - Refuses it, because DBSIZE is not allowed in a cluster
  - Sends it to the shard that owns slot 0
explain: Each shard counts only its own keys, so the total is the sum of every shard's answer.
```

```task
id: cmdpage-flags
title: Read a command's flags
goal: |
  Write the flags `COMMAND INFO` gives for `INCR` to `~/lab/flags.txt`, one per line, in the order the server returns them.
setup: mkdir -p /home/learner/lab
hints:
  - 'With `--raw`, redis-cli prints each element of the nested reply on its own line: the name, the arity, then the flags.'
  - 'The flags are lines 3, 4 and 5 here: `sed -n 3,5p`.'
checks:
  - name: flags.txt lists INCR's flags
    run: cat /home/learner/lab/flags.txt
    expect: |
      write
      denyoom
      fast
solution: |
  redis-cli --raw COMMAND INFO INCR | sed -n 3,5p > ~/lab/flags.txt
  cat ~/lab/flags.txt
```

```task
id: cmdpage-help
title: Count a container's subcommands
goal: |
  Write the number of subcommands `XINFO HELP` lists to `~/lab/xinfo.txt`, as a bare number. Count only the lines that name a subcommand: they are the lines that start with a capital letter.
setup: mkdir -p /home/learner/lab
hints:
  - '`redis-cli --raw XINFO HELP` prints one line per entry. The subcommand lines start at the left margin; the descriptions under them are indented.'
  - 'The first line is a title, `XINFO <subcommand> [<arg> [value] [opt] ...]. Subcommands are:`. It starts with a capital letter too, so count with `grep -c` and take one off, or match only the lines that are a subcommand.'
checks:
  - name: xinfo.txt holds the count
    run: cat /home/learner/lab/xinfo.txt
    expect: "4"
solution: |
  redis-cli --raw XINFO HELP | grep -cE '^(CONSUMERS|GROUPS|STREAM|HELP)' > ~/lab/xinfo.txt
  cat ~/lab/xinfo.txt
```
