---
id: one-shot-and-interactive
title: One-shot and interactive
summary: "redis-cli has two ways to run: one command from the shell, or a prompt that keeps a connection open. Connect to any server by host, port, socket, database or URI, read help for any command or group, repeat a command with -r and -i, and make a failing command fail the shell with -e."
minutes: 35
objectives:
  - Run one command from the shell, and open the interactive prompt
  - Connect with `-h`, `-p`, `-s`, `-n` and `-u`, and name the connection with `--name`
  - Use the prompt's help, `help @group` and its hints
  - Repeat a command with `-r` and `-i`, and pass the last argument from standard input with `-x`
  - Make a failed command set the shell's exit status with `-e`
sources:
  - title: "Redis CLI"
    url: https://redis.io/docs/latest/develop/tools/cli/
  - title: "Client tools"
    url: https://redis.io/docs/latest/develop/tools/
---

## Two ways to run

redis-cli runs in one of two ways, depending on whether you give it a command:

- **One-shot**: `redis-cli GET product:1` connects, sends the command, prints the reply and exits. This is what scripts, checks and most of this course use.
- **Interactive**: `redis-cli` with no command opens a prompt, `127.0.0.1:6379>`, and keeps the connection open while you type commands one after another. It is the prompt you will use at work for exploring.

Commands typed at the prompt and commands on the shell line are the same commands. The prompt adds help, hints, history and a few commands of its own.

## The prompt

A session at the prompt looks like this:

```console
$ redis-cli
127.0.0.1:6379> SET greeting hello
OK
127.0.0.1:6379> GET greeting
"hello"
127.0.0.1:6379> SELECT 2
OK
127.0.0.1:6379[2]> GET greeting
(nil)
127.0.0.1:6379[2]> exit
```

The prompt shows the host and port, and a database number in brackets when it is not 0. `SELECT 2` moved this connection to database 2, where `greeting` does not exist. `exit` or `quit` or Ctrl-D leaves. Two things only the prompt does: as you type a command, it shows a grey **hint** with the rest of the syntax, and Tab completes command names. History is kept in `~/.rediscli_history`.

You can feed the prompt from a pipe too: each line becomes a command, and the replies print one after another. That is how this lesson shows the prompt's own commands:

```console runnable
$ printf 'SET greeting hello\nGET greeting\n' | redis-cli
OK
"hello"
```

## Help at the prompt

`help` followed by a command prints its syntax, summary, version and group, from the same data `COMMAND DOCS` holds:

```console runnable
$ printf 'help GETEX\n' | redis-cli

  GETEX key [EX seconds|PX milliseconds|EXAT unix-time-seconds|PXAT unix-time-milliseconds|PERSIST]
  summary: Returns the string value of a key after setting its expiration time.
  since: 6.2.0
  group: string
```

`help @group` lists every command in a group, such as `@string`, `@list`, `@hash` or `@generic`:

```console runnable
$ printf 'help @hyperloglog\n' | redis-cli

  PFADD key [element [element ...]]
  summary: Adds elements to a HyperLogLog key. Creates the key if it doesn't exist.
  since: 2.8.9

  PFCOUNT key [key ...]
  summary: Returns the approximated cardinality of the set(s) observed by the HyperLogLog key(s).
  since: 2.8.9

  PFDEBUG subcommand key
  summary: Internal commands for debugging HyperLogLog values.
  since: 2.8.9

  PFMERGE destkey [sourcekey [sourcekey ...]]
  summary: Merges one or more HyperLogLog values into a single key.
  since: 2.8.9

  PFSELFTEST (null)
  summary: An internal command for testing HyperLogLog values.
  since: 2.8.9
```

Pressing Tab after `help @` cycles through the groups.

## Choosing the server

By default redis-cli connects to `127.0.0.1` port `6379`, database 0. Each part can be changed:

- **`-h host`** and **`-p port`**: another server.
- **`-s /path/to/socket`**: a Unix socket instead of TCP, when the server has `unixsocket` set.
- **`-n db`**: another database number.
- **`-u redis://user:password@host:port/db`**: all of it in one URI. `rediss://` with two s is TLS.
- **`-a password`** or **`--user name --pass password`**: authentication, which the security module covers. `REDISCLI_AUTH` in the environment keeps the password out of `ps`.
- **`--name`**: a name for the connection, which `CLIENT LIST` shows.

```console runnable
$ redis-cli -n 3 SET only-in-3 yes
OK

$ redis-cli GET only-in-3
(nil)

$ redis-cli -u redis://127.0.0.1:6379/3 GET only-in-3
"yes"

$ redis-cli --name report CLIENT INFO | grep -o ' name=[^ ]*'
 name=report
```

The key exists in database 3 only. The URI's path, `/3`, picked the database. `CLIENT INFO` shows the connection's own entry, and `name=report` is the name given.

## Repeat, and read from standard input

`-r count` sends the command that many times, and `-i seconds` waits between them. `-r -1` repeats for ever, so use it only at a prompt you will stop with Ctrl-C.

```console runnable
$ redis-cli -r 3 INCR visits
(integer) 1
(integer) 2
(integer) 3

$ redis-cli -r 3 -i 0.2 GET visits
"3"
"3"
"3"
```

`-x` reads the **last argument** from standard input, which is how you store a file's contents or a binary value without quoting it on the command line:

```console runnable
$ printf 'line one\nline two\n' > ~/lab/note.txt

$ redis-cli -x SET note < ~/lab/note.txt
OK

$ redis-cli GET note
"line one\nline two\n"
```

The value is the file's bytes exactly, newlines and all, shown escaped as `\n` by the formatted output. `-X tag` does the same for an argument named by a tag anywhere in the command, not just the last one.

## Exit status

A Redis error is a reply, not a failure of redis-cli, so by default redis-cli exits 0 even when the command failed:

```console runnable
$ redis-cli INCR note; echo "exit status $?"
(error) ERR value is not an integer or out of range
exit status 0

$ redis-cli -e INCR note; echo "exit status $?"
ERR value is not an integer or out of range
exit status 1
```

`INCR` on a string that is not a number fails with `ERR value is not an integer or out of range`. Without `-e`, redis-cli printed the error as a reply, `(error) ...`, and exited 0. With `-e` it printed the message to standard error and exited 1. Scripts that must stop on an error use `-e`.

```mistakes
- **Running `redis-cli` with no command in a script.** It opens the prompt and waits for input. Give it the command, or pipe the commands in.
- **Forgetting `-n` when a key "is missing".** The key may be in another database. The prompt shows `[n]` when you are not in database 0.
- **Passing a password with `-a` on a shared machine.** It shows in `ps` and in your shell history. Use `REDISCLI_AUTH` or `--askpass`.
- **Trusting redis-cli's exit status.** It is 0 for a Redis error reply unless you give `-e`.
- **Quoting a large value on the command line.** Use `-x` and standard input instead.
```

## Practice

```quiz
id: cli-e
question: A script runs redis-cli INCR name, and name holds a word. What is the exit status without -e?
options:
  - 1
  - text: 0, because the error is a reply and redis-cli itself succeeded
    correct: true
  - 2
  - It depends on the server
explain: Pass -e to make redis-cli exit 1 when the command returns an error.
```

```quiz
id: cli-x
question: What does -x do?
options:
  - Prints the reply in hex
  - text: Reads the last argument of the command from standard input
    correct: true
  - Runs the command in a transaction
  - Executes the command on every node of a cluster
explain: redis-cli -x SET key < file stores the file's bytes as the value.
```

```task
id: cli-db3
title: A key in another database
goal: |
  Store the string `archived` at the key `status` in database 5, without changing anything in database 0.
hints:
  - '`-n 5` selects database 5 for the one command.'
checks:
  - name: status in db 5 is archived
    run: redis-cli -n 5 --raw GET status
    expect: archived
  - name: db 0 has no status key
    run: redis-cli --raw EXISTS status
    expect: "0"
solution: |
  redis-cli -n 5 SET status archived
```

```task
id: cli-file-value
title: A file as a value
goal: |
  `/home/learner/lab/motd.txt` holds three lines. Store its exact contents, newlines included, at the key `motd`.
setup: |
  mkdir -p /home/learner/lab
  printf 'Welcome.\nMaintenance at 02:00.\nBe kind.\n' > /home/learner/lab/motd.txt
hints:
  - '`redis-cli -x SET motd < file` reads the value from standard input.'
checks:
  - name: motd is as long as the file, newlines included
    run: test "$(redis-cli --raw STRLEN motd)" = "$(wc -c < /home/learner/lab/motd.txt)" && echo same
    expect: same
  - name: it starts with the file's first line
    run: redis-cli --raw GETRANGE motd 0 7
    expect: Welcome.
solution: |
  redis-cli -x SET motd < ~/lab/motd.txt
```
