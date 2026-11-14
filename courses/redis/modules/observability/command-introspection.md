---
id: command-introspection
title: Asking the server about its commands
summary: "The server describes its own commands: how many there are, their flags and ACL categories, which arguments are keys and how each key is used, their documentation, and which ones a module added. Read it all with COMMAND COUNT, LIST, INFO, DOCS, GETKEYS and GETKEYSANDFLAGS, the way client libraries and proxies do."
minutes: 30
objectives:
  - Count and list commands, and filter the list by module, ACL category or pattern
  - Read a command's arity, flags, key positions and ACL categories with COMMAND INFO
  - Find a call's keys, and what it does with each, with COMMAND GETKEYS and GETKEYSANDFLAGS
  - Read a command's documentation with COMMAND DOCS
sources:
  - title: "COMMAND"
    url: https://redis.io/docs/latest/commands/command/
  - title: "COMMAND INFO"
    url: https://redis.io/docs/latest/commands/command-info/
  - title: "Key specifications"
    url: https://redis.io/docs/latest/develop/reference/key-specs/
---

## Counting and listing

Every command the server knows, built in or from a module, can describe itself:

```console runnable
$ rlab stop

$ rlab server 6400
server 6400

$ redis-cli -p 6400 COMMAND COUNT
(integer) 447

$ redis-cli -p 6400 COMMAND LIST | wc -l
669

$ redis-cli -p 6400 COMMAND LIST | grep -c '|'
222
```

`COMMAND COUNT` counts commands, and `COMMAND LIST` lists them with their subcommands too, such as `config|get`: the difference is the subcommands. `FILTERBY` narrows the list by module, ACL category or name pattern:

```console runnable
$ redis-cli -p 6400 COMMAND LIST FILTERBY MODULE timeseries | sort | head -5 | paste -sd ' '
timeseries.CLUSTERSET timeseries.REFRESHCLUSTER ts.add ts.alter ts.create

$ redis-cli -p 6400 COMMAND LIST FILTERBY ACLCAT hyperloglog | sort | paste -sd ' '
pfadd pfcount pfdebug pfmerge pfselftest

$ redis-cli -p 6400 COMMAND LIST FILTERBY PATTERN 'xa*' | sort | paste -sd ' '
xack xackdel xadd xautoclaim
```

## COMMAND INFO

`COMMAND INFO` describes commands the way a client needs them:

```console runnable
$ redis-cli -p 6400 COMMAND INFO get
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

In order: the name; the **arity**, the number of arguments including the name, negative when it's a minimum (`GET` takes exactly 2); its **flags**, such as `readonly` and `fast`; the positions of the first key, the last key, and the step between keys, the old way to find keys; its **ACL categories**; then **tips**, hints such as how to merge replies from several shards; **key specs**, the precise description of its keys; and its subcommands. `MSET` shows the old key positions for a command with many keys:

```console runnable
$ redis-cli -p 6400 COMMAND INFO mset | head -8
mset
-3
write
denyoom
1
-1
2
@write
```

Arity -3 means at least 3 arguments, and keys run from position 1 to the last, `-1`, every 2nd one. Cluster clients use this to route commands, and proxies to know which arguments are keys.

## Keys and what's done to them

`COMMAND GETKEYS` takes a whole call, and answers its keys. `COMMAND GETKEYSANDFLAGS`, from Redis 7.0, also says what the call does to each key:

```console runnable
$ redis-cli -p 6400 COMMAND GETKEYS MSET a 1 b 2
1) "a"
2) "b"

$ redis-cli -p 6400 COMMAND GETKEYS SORT list BY weight_* STORE result
1) "list"
2) "result"

$ redis-cli -p 6400 COMMAND GETKEYSANDFLAGS LMOVE src dst LEFT RIGHT
1) 1) "src"
   2) 1) RW
      2) access
      3) delete
2) 1) "dst"
   2) 1) RW
      2) insert
```

`SORT ... STORE result` has two keys, `list` and `result`, the second known only from the `STORE` option: key specs describe such cases, so a client needn't hard-code them. `LMOVE` reads and writes both its keys, `RW`: it `delete`s from `src` and `insert`s into `dst`. These flags are what ACL key permissions check, as the [[security-and-acls]] module's `%R~` and `%W~` showed.

## COMMAND DOCS

`COMMAND DOCS` gives the documentation the server carries, the same that `redis-cli` uses for its help:

```console runnable
$ redis-cli -p 6400 COMMAND DOCS getex | head -16
getex
summary
Returns the string value of a key after setting its expiration time.
since
6.2.0
group
string
complexity
O(1)
arguments
name
key
type
key
display_text
key

$ redis-cli -p 6400 COMMAND DOCS getex | grep -A1 -x since
since
6.2.0

$ rlab stop
```

A summary, the version it appeared in, its group and complexity, then its arguments, each with its name, type and options. The [[what-redis-is]] module read a command's page on the website; this is the same information, from the server itself, for exactly the version that runs.

```quiz
id: ci-count-list
question: "Why does COMMAND LIST print more lines than COMMAND COUNT says?"
options:
  - "It lists modules separately"
  - text: "It lists subcommands too, such as config|get"
    correct: true
  - "It counts aliases twice"
  - "It includes ACL categories"
explain: "FILTERBY narrows it by module, ACL category or pattern."
```

```quiz
id: ci-arity
question: "COMMAND INFO says MSET has arity -3. What does that mean?"
options:
  - text: "At least 3 arguments, the name included"
    correct: true
  - "Exactly 3 arguments"
  - "At most 3"
  - "3 keys"
explain: "A positive arity is an exact count."
```

```quiz
id: ci-getkeys
question: "Why ask the server with COMMAND GETKEYS instead of hard-coding which arguments are keys?"
options:
  - "It's faster"
  - text: "Some keys depend on options, such as SORT ... STORE, and modules add commands a client can't know"
    correct: true
  - "Hard-coding is forbidden"
  - "Keys change each call"
explain: "Key specs describe every case."
```

```quiz
id: ci-flags
question: "COMMAND GETKEYSANDFLAGS LMOVE src dst LEFT RIGHT says RW delete for src. What does that tell?"
options:
  - text: "LMOVE reads and writes src, and deletes from it"
    correct: true
  - "src is deleted entirely"
  - "src is read-only"
  - "The user may not touch src"
explain: "ACL %R~ and %W~ permissions check these flags."
```

```quiz
id: ci-docs
question: "Where does redis-cli get its help text for commands?"
options:
  - "From the internet"
  - text: "From COMMAND DOCS, the documentation the server carries"
    correct: true
  - "From man pages"
  - "From redis.conf"
explain: "It matches exactly the version that runs."
```

```task
id: ci-module-cmds
title: Count a module's commands
goal: |
  A server runs on 6400. Write the number of commands the JSON module, named `ReJSON`, adds, into `~/json-cmds.txt`.
setup: |
  rlab stop > /dev/null 2>&1
  rlab server 6400 > /dev/null
  rm -f /home/learner/json-cmds.txt
hints:
  - "`COMMAND LIST FILTERBY MODULE ReJSON`."
checks:
  - name: the file holds the count
    run: '[ "$(tr -d " \n" < ~/json-cmds.txt)" = "$(redis-cli -p 6400 COMMAND LIST FILTERBY MODULE ReJSON | wc -l | tr -d " ")" ] && [ "$(tr -d " \n" < ~/json-cmds.txt)" -gt 0 ] && echo right'
    expect: right
solution: |
  redis-cli -p 6400 COMMAND LIST FILTERBY MODULE ReJSON | wc -l > ~/json-cmds.txt
```
