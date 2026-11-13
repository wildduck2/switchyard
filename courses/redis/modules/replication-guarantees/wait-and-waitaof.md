---
id: wait-and-waitaof
title: WAIT and WAITAOF
summary: "Wait for your own writes to reach replicas with WAIT, and to reach disks with WAITAOF: read the counts they answer, see what a timeout means and what it doesn't undo, and why neither makes Redis strongly consistent."
minutes: 35
objectives:
  - Use WAIT to wait until a number of replicas have received this connection's writes, and read its answer
  - Explain what happens to a write when WAIT times out
  - Use WAITAOF to wait for this connection's writes to be fsynced to the local AOF and to replicas' AOFs
  - Say what WAIT and WAITAOF guarantee in a failover, and what they don't
sources:
  - title: "WAIT"
    url: https://redis.io/docs/latest/commands/wait/
  - title: "WAITAOF"
    url: https://redis.io/docs/latest/commands/waitaof/
  - title: "Redis replication"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/replication/
---

## WAIT

The previous lesson lost a write the primary had acknowledged, because no replica had it yet. A client that needs to know more than "the primary has it" can ask the primary to hold its answer:

```
WAIT numreplicas timeout
```

`WAIT` blocks the connection until at least `numreplicas` replicas have acknowledged **every write this connection made before it**, or until `timeout` milliseconds pass, and then answers with the number of replicas that had acknowledged them. A timeout of 0 means wait for ever.

Give the lab server two replicas:

```console runnable
$ rlab replicas 2
replica 6380
replica 6381
```

`WAIT` has to run on the same connection as the write it waits for, so send both through one `redis-cli`, on its standard input:

```console runnable
$ printf 'SET order:1 paid\nWAIT 2 1000\n' | redis-cli
OK
(integer) 2
```

Both replicas had the write when `WAIT` answered, well inside the second it was allowed. To find out, the primary asks its replicas for their offsets (`REPLCONF GETACK`) and compares them with the offset just after this connection's last write.

A new connection has written nothing, so every replica has already acknowledged all of its writes, and `WAIT` answers at once. That's why a separate `redis-cli WAIT` proves nothing about an earlier `redis-cli SET`:

```console runnable
$ redis-cli WAIT 2 0
(integer) 2
```

## When WAIT times out

Freeze one replica, as in the previous lesson, so it stops acknowledging:

```console runnable
$ kill -STOP $(cat /var/lib/rlab/6381/pid)

$ printf 'SET order:2 paid\nWAIT 2 1000\n' | redis-cli
OK
(integer) 1
(1.03s)
```

This time `WAIT` held the answer for the whole second and then answered 1: only 6380 acknowledged. The `(1.03s)` line is `redis-cli`'s own: writing to a terminal, it adds how long a slow command took. The write is not undone:

```console runnable
$ redis-cli GET order:2
"paid"
```

`WAIT` reports; it never rolls a write back. When it answers fewer replicas than asked, the write is on the primary and on some replicas, and the client has to decide what that means: retry, report the write as uncertain, or accept it. Wake the frozen replica, and it applies order 2 from where it stopped:

```console runnable
$ kill -CONT $(cat /var/lib/rlab/6381/pid)

$ i=0; until [ "$(redis-cli -p 6381 GET order:2)" = paid ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6381 GET order:2
"paid"
```

`WAIT` only makes sense on a primary. A replica refuses it, and the error recalls why: a writable replica's own writes go nowhere:

```console runnable
$ redis-cli -p 6380 WAIT 1 0
(error) ERR WAIT cannot be used with replica instances. Please also note that since Redis 4.0 if a replica is configured to be writable (which is not the default) writes to replicas are just local and are not propagated.
```

## What WAIT guarantees

`WAIT 2` returning 2 means two replicas had received the write **into memory**. It does not mean:

- **That the write survives every failover.** If the primary dies and the replica promoted is one that hadn't acknowledged, the write is lost. Sentinel prefers the replica with the most data, so a write acknowledged by a majority usually survives, but nothing makes that certain. The `WAIT` page puts it plainly: `WAIT` does not make Redis a strongly consistent store.
- **That the write is on a disk.** A replica that acknowledged and then lost power has lost it, unless it had already written it to its AOF. That is `WAITAOF`'s job.
- **That other connections see it.** Reads on a replica that didn't acknowledge may still miss it.

What it does give: when `WAIT` answers N, losing the write takes losing the primary **and** promoting one of the replicas that didn't have it, rather than losing the primary alone.

## WAITAOF

Redis 7.2 added the disk version:

```
WAITAOF numlocal numreplicas timeout
```

It blocks until this connection's writes are **fsynced to the AOF** on the local server (`numlocal`, 0 or 1) and on at least `numreplicas` replicas, or until the timeout, and answers with two numbers: whether the local server has fsynced them (1 or 0), and how many replicas have.

It needs the AOF. The lab server runs without one:

```console runnable
$ redis-cli WAITAOF 1 0 0
(error) ERR WAITAOF cannot be used when numlocal is set but appendonly is disabled.
```

With `numlocal` 0 it runs, but the replicas have no AOF either, so none of them ever fsyncs the write, and the timeout ends the wait a second later:

```console runnable
$ printf 'SET order:3 paid\nWAITAOF 0 2 1000\n' | redis-cli
OK
1) (integer) 0
2) (integer) 0
(1.10s)
```

Turn the AOF on, on all three servers. `CONFIG SET appendonly yes` starts writing a fresh AOF in the background; the loop waits for each server to finish it:

```console runnable
$ for p in 6379 6380 6381; do redis-cli -p $p CONFIG SET appendonly yes; done
OK
OK
OK

$ for p in 6379 6380 6381; do i=0; until redis-cli -p $p INFO persistence | grep -q '^aof_rewrite_in_progress:0' && redis-cli -p $p INFO persistence | grep -q '^aof_rewrite_scheduled:0' || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; done

$ printf 'SET order:4 paid\nWAITAOF 1 2 5000\n' | redis-cli
OK
1) (integer) 1
2) (integer) 2
(1.88s)
```

The write is fsynced on the primary and on both replicas, and it took 1.88 seconds. With `appendfsync everysec`, the default, each server fsyncs its AOF once a second, and a replica reports what it has fsynced in its next acknowledgement, so a wait of one to two seconds is normal, and a timeout of one second is too short: run with 1000, this same command answered 1 and 0. With `appendfsync always`, every write is fsynced before it is answered, and the local count is 1 at once.

Like `WAIT`, it refuses to run on a replica:

```console runnable
$ redis-cli -p 6380 WAITAOF 1 0 0
(error) ERR WAITAOF cannot be used with replica instances. Please also note that writes to replicas are just local and are not propagated.
```

Put the servers back as they were:

```console runnable
$ redis-cli CONFIG SET appendonly no
OK

$ rlab stop
```

## Choosing between them

| You want | Use |
| --- | --- |
| The write in at least N replicas' memory | `WAIT N timeout` |
| The write on the primary's disk | `WAITAOF 1 0 timeout`, or `appendfsync always` |
| The write on the disks of N replicas | `WAITAOF 0 N timeout` (replicas need `appendonly yes`) |
| Both | `WAITAOF 1 N timeout` |

Both cost latency, a round trip to the replicas or an fsync, on every write that waits, so they belong on the writes that matter: a payment, not a page view. Neither touches other clients: a connection that never calls them pays nothing.

## Practice

```quiz
id: ww-answer
question: "A client runs `SET k v` then `WAIT 3 500`, and gets `(integer) 2`. What happened?"
options:
  - The SET was rolled back because a replica was missing
  - text: Only two replicas had acknowledged the write when the 500 ms ran out. The write stays
    correct: true
  - Two replicas wrote it to disk
  - The primary has two replicas in all
explain: WAIT reports how many replicas acknowledged. It never undoes a write.
```

```quiz
id: ww-connection
question: "In a shell, `redis-cli SET k v` and then `redis-cli WAIT 1 0` answers 1 at once. What did it prove about the SET?"
options:
  - That one replica has it
  - That one replica has it on disk
  - text: Nothing. The second redis-cli is a new connection with no writes, so WAIT has nothing to wait for
    correct: true
  - That the SET failed
explain: WAIT covers the writes of the connection it runs on. Send the write and the WAIT on one connection.
```

```quiz
id: ww-zero
question: What does a timeout of 0 mean in `WAIT 2 0`?
options:
  - Don't wait, answer at once
  - Wait the default 1000 ms
  - text: Wait for ever, until two replicas acknowledge
    correct: true
  - Wait until the next replica ping
explain: 0 blocks with no limit. Use a real timeout unless you are sure the replicas are there.
```

```quiz
id: ww-consistent
question: "`WAIT 1 1000` answered 1. Can the write still be lost?"
options:
  - text: Yes. If the primary dies and a replica that hadn't acknowledged is promoted, or if the replica loses it before writing it to disk
    correct: true
  - No, WAIT makes the write durable everywhere
  - No, Sentinel never promotes a replica that missed a write
  - Only if the primary was restarted with persistence off
explain: WAIT narrows the window. It doesn't make Redis strongly consistent.
```

```quiz
id: ww-aof-error
question: "`WAITAOF 1 0 0` answers `ERR WAITAOF cannot be used when numlocal is set but appendonly is disabled`. What is the fix if you need the local fsync?"
options:
  - Use `WAITAOF 0 1 0`
  - text: Turn the AOF on, `CONFIG SET appendonly yes`
    correct: true
  - Run it on a replica
  - Set `appendfsync always`
explain: numlocal 1 means "fsynced to my AOF", which needs an AOF.
```

```quiz
id: ww-aof-replicas
question: "The primary has the AOF on, its two replicas don't. What does `WAITAOF 1 2 1000` answer after a write?"
options:
  - text: "1 and 0: the local fsync happens, but replicas without an AOF never fsync the write"
    correct: true
  - "1 and 2, since the replicas have the write in memory"
  - An error, since the replicas have no AOF
  - "0 and 0"
explain: A replica counts only once its own AOF has the write on disk.
```

```quiz
id: ww-replica
question: What does `WAIT` answer on a replica?
options:
  - The number of replicas of its primary
  - 0 at once
  - text: An error. WAIT works only on a primary
    correct: true
  - It waits for its primary to acknowledge
explain: Writes made on a replica are not sent anywhere, so there is nothing to wait for. WAITAOF refuses too.
```

```task
id: ww-task
title: Writes on two disks
goal: |
  The lab server on 6379 has a replica on 6380, and neither keeps an AOF. Make it so that a write on 6379 followed by `WAITAOF 1 1 5000` on the same connection answers 1 and 1.
setup: |
  kill -CONT $(cat /var/lib/rlab/*/pid 2>/dev/null) 2>/dev/null
  rlab stop > /dev/null 2>&1
  redis-cli CONFIG SET appendonly no > /dev/null
  rlab replicas 1 > /dev/null
hints:
  - "WAITAOF counts a server only once it has fsynced the write to its own AOF."
  - "`CONFIG SET appendonly yes` on 6379, and on 6380 with `-p 6380`."
checks:
  - name: the replica keeps an AOF
    run: redis-cli -p 6380 CONFIG GET appendonly
    expect: |
      appendonly
      yes
  - name: a write is fsynced on both servers
    run: printf 'SET ww:probe 1\nWAITAOF 1 1 5000\n' | redis-cli
    expect: |
      OK
      1
      1
    within: 10
solution: |
  redis-cli CONFIG SET appendonly yes
  redis-cli -p 6380 CONFIG SET appendonly yes
```
