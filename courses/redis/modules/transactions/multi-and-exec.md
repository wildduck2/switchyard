---
id: multi-and-exec
title: MULTI, EXEC and DISCARD
summary: "Group commands into a transaction: MULTI starts queueing, EXEC runs the whole queue with no other client's command in between, DISCARD drops it. See the two kinds of error, a bad command that aborts the transaction at EXEC and a runtime error that fails alone while the rest commit, and why Redis has no rollback."
minutes: 30
objectives:
  - Queue commands with `MULTI` and run them with `EXEC`, reading each reply
  - Drop a queued transaction with `DISCARD`
  - Tell a queueing error, which aborts the transaction, from a runtime error, which does not
  - Explain what a transaction guarantees, and why there is no rollback
  - Know which commands behave differently inside a transaction
sources:
  - title: "Transactions"
    url: https://redis.io/docs/latest/develop/using-commands/transactions/
  - title: "MULTI"
    url: https://redis.io/docs/latest/commands/multi/
  - title: "EXEC"
    url: https://redis.io/docs/latest/commands/exec/
---

## A transaction on one connection

A transaction belongs to a connection: `MULTI` puts it into queueing mode, the next commands are queued instead of run, and `EXEC` runs the queue. One `redis-cli` invocation is one connection, so the commands below are piped into a single `redis-cli`:

```console runnable
$ printf 'MULTI\nINCRBY account:a -30\nINCRBY account:b 30\nEXEC\n' | redis-cli
OK
QUEUED
QUEUED
1) (integer) -30
2) (integer) 30
```

`MULTI` replied `OK`, each command `QUEUED`, and `EXEC` returned the list of replies, one per queued command, in order. While `EXEC` runs the queue, no other client's command runs: the transfer is all-or-nothing as far as any reader can see.

Separate `redis-cli` calls would be separate connections, and the second would know nothing of the first's `MULTI`:

```console runnable
$ redis-cli MULTI; redis-cli INCR x; redis-cli EXEC
OK
(integer) 1
(error) ERR EXEC without MULTI
```

## DISCARD

`DISCARD` drops the queue and leaves queueing mode:

```console runnable
$ printf 'MULTI\nINCR counter\nDISCARD\nGET counter\n' | redis-cli
OK
QUEUED
OK
(nil)
```

The `INCR` never ran.

## Errors while queueing

A command that cannot even be queued, an unknown command or a wrong number of arguments, is rejected when sent, and `EXEC` then refuses the whole transaction:

```console runnable
$ printf 'MULTI\nINCR a\nINCRR b\nEXEC\nGET a\n' | redis-cli
OK
QUEUED
(error) ERR unknown command 'INCRR', with args beginning with: 'b' 
(error) EXECABORT Transaction discarded because of previous errors.
(nil)
```

`INCR a` did not run either.

## Errors while running

A command that is valid but fails when it runs, such as a list command on a string, fails on its own; the others in the transaction still run:

```console runnable
$ printf 'MULTI\nSET s hello\nLPUSH s world\nINCR n\nEXEC\n' | redis-cli
OK
QUEUED
QUEUED
QUEUED
1) OK
2) (error) WRONGTYPE Operation against a key holding the wrong kind of value
3) (integer) 1
```

`SET` and `INCR` applied, and nothing undid them. **Redis has no rollback.** Runtime errors in a transaction are programming errors, a wrong type or a wrong key, that tests should catch; rolling back would cost every transaction bookkeeping for a case that should not happen in production. Check each reply in `EXEC`'s list.

## What a transaction guarantees

- **Isolation:** the queued commands run back to back; no other client's command runs between them.
- **All or nothing to start:** either `EXEC` runs every queued command or, after a queueing error or a `DISCARD`, none.
- **Not:** rollback after a runtime error, or reading a value and deciding inside the transaction. Commands are queued blind; their replies arrive only with `EXEC`. To decide based on current data, watch it with `WATCH` (next lesson) or move the logic into a script.

A transaction is usually also pipelined: the client sends `MULTI`, the commands and `EXEC` together and reads all the replies at once.

## Inside a transaction

Some commands change behaviour or are refused while queueing:

```console runnable
$ printf 'MULTI\nMULTI\nWATCH a\nBLPOP emptylist 5\nEXEC\n' | redis-cli
OK
(error) ERR MULTI calls can not be nested
(error) ERR WATCH inside MULTI is not allowed
QUEUED
1) (nil)
```

`MULTI` cannot nest, `WATCH` must come before `MULTI`, and a blocking command such as `BLPOP` does not block in a transaction: it returns at once as if its timeout had passed. `CLIENT INFO` shows a connection's state: `multi` is the number of queued commands, or -1 outside a transaction.

```mistakes
- **Sending MULTI and EXEC on different connections.** A transaction belongs to one connection.
- **Expecting a rollback after a runtime error.** The other commands stay applied; check each reply.
- **Reading a value inside MULTI to decide what to write.** Replies arrive only at EXEC; use WATCH or a script.
- **Putting a blocking command in a transaction.** It does not block there.
```

## Practice

```quiz
id: me-runtime
question: In a transaction, SET k 1 and then LPUSH k x run. What is k afterwards?
options:
  - It does not exist; the transaction rolled back
  - text: '"1", since SET applied and LPUSH failed alone'
    correct: true
  - A list
  - Unchanged from before
explain: Redis has no rollback.
```

```quiz
id: me-queue-error
question: A command in the queue is misspelled. What does EXEC do?
options:
  - Runs the others
  - text: Refuses the whole transaction with EXECABORT
    correct: true
  - Runs everything up to the bad command
  - Waits
explain: A queueing error aborts the transaction.
```

```task
id: me-transfer
title: A transfer
goal: |
  In one transaction, move 25 from `wallet:ana` to `wallet:ben`: decrease the first by 25 and increase the second by 25. Both start at 100.
setup: |
  redis-cli SET wallet:ana 100 >/dev/null
  redis-cli SET wallet:ben 100 >/dev/null
hints:
  - "`printf 'MULTI\\nDECRBY wallet:ana 25\\nINCRBY wallet:ben 25\\nEXEC\\n' | redis-cli`"
checks:
  - name: the balances moved
    run: redis-cli MGET wallet:ana wallet:ben | tr '\n' ' '
    expect: "75 125 "
solution: |
  printf 'MULTI\nDECRBY wallet:ana 25\nINCRBY wallet:ben 25\nEXEC\n' | redis-cli
```

```task
id: me-replies
title: Read the replies
goal: |
  Run a transaction that sets `tx:a` to `1`, pushes `x` onto `tx:a` as if it were a list, and increments `tx:b`. Write `EXEC`'s replies, as `redis-cli` prints the whole session with `--raw`, to `~/lab/tx.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL tx:a tx:b >/dev/null
hints:
  - "`printf 'MULTI\\nSET tx:a 1\\nLPUSH tx:a x\\nINCR tx:b\\nEXEC\\n' | redis-cli --raw > ~/lab/tx.txt`"
checks:
  - name: the WRONGTYPE error is recorded
    run: grep -c WRONGTYPE /home/learner/lab/tx.txt
    expect: "1"
  - name: the other commands applied
    run: echo "$(redis-cli GET tx:a) $(redis-cli GET tx:b)"
    expect: "1 1"
solution: |
  printf 'MULTI\nSET tx:a 1\nLPUSH tx:a x\nINCR tx:b\nEXEC\n' | redis-cli --raw > ~/lab/tx.txt
```
