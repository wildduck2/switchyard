---
id: crash-reports-and-debug
title: Crash reports and debugging
summary: "When Redis crashes, it writes a bug report to its log: the signal, the stack trace, INFO, the clients, and a memory test. Crash a server on purpose with DEBUG SEGFAULT and read the report, see what a failed assertion leaves, then check RDB and AOF files with redis-check-rdb and redis-check-aof, take a snapshot from a live server with redis-cli --rdb, and attach a debugger the way the debugging guide does."
minutes: 40
objectives:
  - 'Read a crash report: the signal, the stack trace, and the server state it records'
  - Check RDB and AOF files with redis-check-rdb and redis-check-aof
  - Take a snapshot of a running server with redis-cli --rdb, and its functions with --functions-rdb
  - Describe how to attach gdb to a running server, and what to collect for a bug report
sources:
  - title: "Debugging Redis"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/debugging/
  - title: "DEBUG"
    url: https://redis.io/docs/latest/commands/debug/
---

## A crash on purpose

`DEBUG SEGFAULT` makes the server crash, as a bug would: it writes to an invalid address, and the kernel sends it `SIGSEGV`, signal 11. Redis catches the signal long enough to write a bug report to its log:

```console runnable
$ rlab stop

$ rlab server 6400
server 6400

$ redis-cli -p 6400 SET greeting hello
OK

$ redis-cli -p 6400 DEBUG SEGFAULT
Error: Server closed the connection

$ redis-cli -p 6400 PING
Could not connect to Redis at 127.0.0.1:6400: Connection refused

$ grep -c '' /var/lib/rlab/6400/log
683

$ grep -E '===|crashed by signal|Crashed running|^-+ ' /var/lib/rlab/6400/log | sed 's/^[0-9]*:M [0-9]* [A-Z][a-z]* [0-9]* //' | cut -c 1-100
=== REDIS BUG REPORT START: Cut & paste starting from here ===
01:40:36.787 # Redis 8.10.3 crashed by signal: 11, si_code: 2
01:40:36.787 # Crashed running the instruction at: 0xaaaae8012150
------ STACK TRACE ------
------ STACK TRACE DONE ------
------ REGISTERS ------
------ INFO OUTPUT ------
------ CLIENT LIST OUTPUT ------
------ CURRENT CLIENT INFO ------
------ EXECUTING CLIENT INFO ------
------ MODULES INFO OUTPUT ------
------ CONFIG DEBUG OUTPUT ------
------ FAST MEMORY TEST ------
------ DUMPING CODE AROUND EIP ------
=== REDIS BUG REPORT END. Make sure to include from START to END. ===
```

The server is gone, and its log grew by hundreds of lines. The report runs from `Cut & paste starting from here` to `END`, and it's what a bug report needs, whole:

- The version, the signal, and the address of the instruction that crashed.
- The **stack trace**: the functions that led to the crash, with names, since Redis is built with symbols.
- The registers, the `INFO` output at the moment of the crash, the `CLIENT LIST`, and the client whose command was running.
- The modules loaded, the settings, a short memory test, since bad RAM causes crashes that look like bugs, and the machine code around the crash.

Read the top of the stack trace:

```console runnable
$ sed -n '/STACK TRACE/,/^$/p' /var/lib/rlab/6400/log | sed 's/^[0-9]*:M [0-9]* [A-Z][a-z]* [0-9]* [0-9:.]* //' | head -8
------ STACK TRACE ------
EIP:
/usr/bin/redis-server *:6400(debugCommand+0x270) [0xaaaae8012150]

------ STACK TRACE DONE ------
```

On this build, the trace names only the function that crashed: `debugCommand`, the code behind `DEBUG`, and the offset inside it. Where the platform supports it, the trace lists the whole chain of calls that led there. A real crash points at a real function, and the client sections say which command and which client triggered it. Redis keeps nothing after a crash but what's on disk, so a crash is also a test of the persistence the [[persistence-strategy]] module chose.

## A failed assertion

Redis checks its own invariants with assertions. A failed one stops the server with its own report: `DEBUG ASSERT` makes one fail:

```console runnable
$ rm -f /var/lib/rlab/6400/pid; rlab server 6400
server 6400

$ redis-cli -p 6400 DEBUG ASSERT
Error: Server closed the connection

$ grep -E 'ASSERTION FAILED|==>' /var/lib/rlab/6400/log | sed 's/^[0-9]*:M [0-9]* [A-Z][a-z]* [0-9]* [0-9:.]* //' | head -4
# === ASSERTION FAILED CLIENT CONTEXT ===
# === ASSERTION FAILED OBJECT CONTEXT ===
# === RECURSIVE ASSERTION FAILED ===
# ==> debug.c:586 '1 == 2' is not true
```

The report says which assertion failed, in which file and line, and adds the client and the object involved. That's the most useful line of a report for the Redis developers.

## Checking files

`redis-check-rdb` reads an RDB file and checks every key; `redis-check-aof` does the same for an AOF, and can cut off a broken tail. Save a dataset, check it, then check a copy cut off in the middle, as a crash during a copy would leave it:

```console runnable
$ rm -f /var/lib/rlab/6400/pid; rlab server 6400
server 6400

$ redis-cli -p 6400 DEBUG POPULATE 5000 k 100; redis-cli -p 6400 SAVE
OK
OK

$ redis-check-rdb /var/lib/rlab/6400/dump.rdb | grep -E 'looks OK|keys read'
[offset 147875] \o/ RDB looks OK! \o/
[info] 5000 keys read

$ head -c 100000 /var/lib/rlab/6400/dump.rdb > ~/cut.rdb

$ redis-check-rdb ~/cut.rdb | sed -n '/ERROR/,$p'
--- RDB ERROR DETECTED ---
[offset 99996] Unexpected EOF reading RDB file
[additional info] While doing: read-key
[additional info] Reading type 0 (string)
[info] 3381 keys read
[info] 0 expires
[info] 0 already expired
[info] 0 subexpires

$ rm ~/cut.rdb
```

The check of the whole file says `RDB looks OK`. The cut copy fails with the offset, the key being read, and how many keys were read before: a server would refuse to start from it. The [[rdb]] and [[aof]] modules used both tools.

## A snapshot from a live server

`redis-cli --rdb` takes a snapshot of a running server, over the network, the way a replica's full sync does, and saves it locally: a backup that needs no access to the server's disk. `--functions-rdb` saves only the functions:

```console runnable
$ redis-cli -p 6400 --rdb ~/snapshot.rdb
sending REPLCONF capa eof
sending REPLCONF rdb-only 1
SYNC sent to master, writing bytes of bulk transfer until EOF marker to '/home/learner/snapshot.rdb'
Transfer finished with success after 147958 bytes

$ redis-check-rdb ~/snapshot.rdb | grep 'keys read'
[info] 5000 keys read

$ redis-cli -p 6400 --functions-rdb ~/functions.rdb
sending REPLCONF capa eof
sending REPLCONF rdb-only 1
sending REPLCONF rdb-filter-only functions
SYNC sent to master, writing bytes of bulk transfer until EOF marker to '/home/learner/functions.rdb'
Transfer finished with success after 172 bytes

$ rm ~/snapshot.rdb ~/functions.rdb
```

The server forked to produce it, so the same memory cost applies as for `BGSAVE`.

## A debugger

For a crash that a report doesn't explain, or a server that hangs, the debugging guide attaches **gdb** to the running process. This lab has no gdb, so here are the steps:

1. `gdb $(command -v redis-server) $(pidof redis-server)` attaches, and stops the server: every client waits while you look.
2. `bt` prints the stack of the main thread, `info registers` the registers, and `continue` lets the server run until it crashes.
3. `gcore` writes a core file, a snapshot of the process's memory, which can be read later, away from production. It contains all the data, so treat it as such.

What to send with a bug report: the whole crash report from the log, `INFO everything`, the version, the operating system, and what the server was doing. `DEBUG` has more subcommands for developers; `DEBUG HELP` lists them, and the [[performance]] module used the ones that help tuning.

```console runnable
$ rlab stop
```

```quiz
id: cr-report
question: "Where does Redis write its crash report?"
options:
  - text: "To its log, from Cut & paste starting from here to END"
    correct: true
  - "To a core file"
  - "To the RDB file"
  - "Nowhere"
explain: "Send it whole with a bug report."
```

```quiz
id: cr-contents
question: "What does a crash report include?"
options:
  - text: "The signal, a stack trace, registers, INFO, the client list and a memory test"
    correct: true
  - "Every key"
  - "The config file"
  - "Only the signal"
explain: "The client list shows which command was running."
```

```quiz
id: cr-memtest
question: "Why does the report run a memory test?"
options:
  - text: "Bad RAM causes crashes that look like software bugs"
    correct: true
  - "To free memory"
  - "To save data"
  - "To restart faster"
explain: "A crash that never repeats on other machines may be hardware."
```

```quiz
id: cr-check-rdb
question: "What does redis-check-rdb report for a file cut off in the middle?"
options:
  - text: "An error with the offset, the key being read, and how many keys it read before"
    correct: true
  - "RDB looks OK"
  - "Nothing"
  - "A repaired file"
explain: "A server refuses to start from such a file."
```

```quiz
id: cr-cli-rdb
question: "What does redis-cli --rdb do?"
options:
  - text: "Takes a snapshot of a running server over the network, like a replica's sync, and saves it locally"
    correct: true
  - "Loads an RDB into the server"
  - "Checks an RDB file"
  - "Deletes the server's RDB"
explain: "The server forks to produce it."
```

```quiz
id: cr-gdb
question: "What happens to clients while gdb is attached to a stopped server?"
options:
  - text: "They wait: the whole server is stopped until continue"
    correct: true
  - "They're served by a replica"
  - "Nothing"
  - "They're disconnected"
explain: "A core file from gcore can be examined later, away from production."
```

```task
id: cr-check
title: Which file is broken
goal: |
  Two RDB files are in `~/lab/backups`: `monday.rdb` and `tuesday.rdb`. One of them is cut off. Write the name of the good one, such as `monday.rdb`, into `~/good.txt`.
setup: |
  rlab stop > /dev/null 2>&1
  f=/var/tmp/redis-fixtures
  if [ ! -f $f/cr-check-monday.rdb ]; then
    mkdir -p $f
    rlab server 6400 > /dev/null
    redis-cli -p 6400 DEBUG POPULATE 3000 k 100 > /dev/null
    redis-cli -p 6400 SAVE > /dev/null
    cp /var/lib/rlab/6400/dump.rdb $f/cr-check-monday.rdb
    rlab stop > /dev/null 2>&1
  fi
  mkdir -p /home/learner/lab/backups
  cp $f/cr-check-monday.rdb /home/learner/lab/backups/monday.rdb
  head -c 50000 $f/cr-check-monday.rdb > /home/learner/lab/backups/tuesday.rdb
  rm -f /home/learner/good.txt
hints:
  - "`redis-check-rdb <file>` says `RDB looks OK` for a good file."
checks:
  - name: the file names the good backup
    run: tr -d ' \n' < ~/good.txt
    expect: monday.rdb
solution: |
  for f in monday.rdb tuesday.rdb; do redis-check-rdb ~/lab/backups/$f | grep -q 'looks OK' && echo $f > ~/good.txt || true; done
```
