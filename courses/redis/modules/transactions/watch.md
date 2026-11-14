---
id: watch
title: WATCH and optimistic locking
summary: "Make a read-then-write safe without locks: WATCH keys, read them, queue writes in MULTI, and EXEC runs only if no watched key changed meanwhile, returning nil otherwise so the client retries. See a conflict happen with two clients, what counts as a change (including your own writes and expiry), UNWATCH, and when a script is the better tool."
minutes: 30
objectives:
  - Explain optimistic locking, and how `WATCH` implements it
  - Write a check-and-set with `WATCH`, `GET`, `MULTI` and `EXEC`, and handle the nil reply by retrying
  - Show a conflict between two clients
  - Know what counts as a change to a watched key, and clear watches with `UNWATCH`
  - Choose between `WATCH` and a script
sources:
  - title: "Transactions: optimistic locking"
    url: https://redis.io/docs/latest/develop/using-commands/transactions/
  - title: "WATCH"
    url: https://redis.io/docs/latest/commands/watch/
  - title: "UNWATCH"
    url: https://redis.io/docs/latest/commands/unwatch/
---

## Check, then set

A withdrawal must check the balance before it subtracts. `MULTI` alone cannot do that, since queued commands return nothing until `EXEC`. Reading first and then writing in a transaction has a gap: another client can change the balance between the read and the `EXEC`.

**Optimistic locking** closes the gap without locking anyone out: read, prepare the write, and commit only if nothing changed; if something did, start over. `WATCH key...` marks keys on the connection; `EXEC` then runs the transaction only if none of them was modified since the `WATCH`, and otherwise returns nil and runs nothing.

## No conflict

```console runnable
$ redis-cli SET balance 100
OK

$ { echo WATCH balance; echo GET balance; echo MULTI; echo DECRBY balance 30; echo EXEC; } | redis-cli
OK
"100"
OK
QUEUED
1) (integer) 70
```

The client read 100, decided 30 was affordable, and committed.

## A conflict

Now a second client changes the balance between the first client's read and its `EXEC`. The `sleep`s only stage the timing that busy servers produce on their own:

```console runnable
$ redis-cli SET balance 100 > /dev/null; (sleep 0.3; redis-cli SET balance 10 > /dev/null) & { echo WATCH balance; echo GET balance; sleep 0.6; echo MULTI; echo DECRBY balance 30; echo EXEC; echo GET balance; } | redis-cli; wait
OK
"100"
OK
QUEUED
(nil)
"10"
```

`EXEC` returned nil: the watched key changed, so the `DECRBY` never ran, and the balance is the other client's 10, not -20. The client now repeats the whole read-decide-write from the start, sees 10, and declines the withdrawal. In code it is a loop:

```text
loop:
  WATCH balance
  b = GET balance
  if b < amount: UNWATCH; refuse
  MULTI; DECRBY balance amount
  if EXEC returned nil: retry the loop
```

Under low contention a retry is rare and costs nothing; under heavy contention on one key, clients can retry many times, and a script is better.

## What counts as a change

Any write to a watched key aborts the transaction, even one that sets the same value, even one by the watching connection itself, and also the key expiring or being evicted:

```console runnable
$ { echo WATCH w; echo SET w 1; echo MULTI; echo INCR w; echo EXEC; } | redis-cli
OK
OK
OK
QUEUED
(nil)

$ redis-cli SET short 1 PX 200 > /dev/null; { echo WATCH short; sleep 0.5; echo MULTI; echo SET short 2; echo EXEC; } | redis-cli
OK
OK
QUEUED
(nil)
```

Watches last until `EXEC`, `DISCARD` or `UNWATCH`, and are dropped if the connection closes. `WATCH` takes several keys, and any one changing aborts the transaction. `CLIENT INFO`'s `watch` field counts them:

```console runnable
$ printf 'WATCH a b c\nCLIENT INFO\n' | redis-cli | tr ' ' '\n' | grep '^watch='
watch=3
```

## UNWATCH

`UNWATCH` drops every watch on the connection, for the path where the client decides not to write at all, so a later unrelated transaction on the same connection is not aborted by them:

```console runnable
$ { echo WATCH balance; echo UNWATCH; echo MULTI; echo INCR visits; echo EXEC; } | redis-cli
OK
OK
OK
QUEUED
1) (integer) 1
```

## WATCH or a script?

`WATCH` keeps the logic in the client, in any language, and needs no server-side code. A script, covered in the next module, runs the read and the write inside Redis atomically, so it never retries and never sends a value back and forth. Prefer a script when one key is hot or the logic is simple; use `WATCH` when the decision needs data or code the client has and the server does not.

```mistakes
- **Ignoring a nil EXEC.** It means nothing ran; retry from the WATCH.
- **Writing to a watched key before MULTI on the same connection.** Your own write aborts the transaction too.
- **Forgetting UNWATCH on the refuse path.** The watch lingers until the next EXEC.
- **Retrying forever on a hot key.** Bound the retries, or use a script.
```

## Practice

```quiz
id: wa-nil
question: EXEC returns nil after a WATCH. What happened?
options:
  - The commands ran and returned nothing
  - text: A watched key changed, so nothing ran
    correct: true
  - The connection dropped
  - The transaction is still queued
explain: Retry from the WATCH.
```

```quiz
id: wa-own
question: A client WATCHes k, then itself runs SET k 5, then MULTI, INCR k, EXEC. What does EXEC do?
options:
  - Runs INCR
  - text: Returns nil; the client's own write counts as a change
    correct: true
  - Fails with an error
  - Ignores the watch
explain: Any write to a watched key counts.
```

```task
id: wa-cas
title: Check and set
goal: |
  `stock:widget` holds 3. With `WATCH`, read it, and in a transaction decrease it by 1 and push `order:1` onto the list `orders`, all in one `redis-cli` session.
setup: |
  redis-cli SET stock:widget 3 >/dev/null
  redis-cli DEL orders >/dev/null
hints:
  - "`{ echo WATCH stock:widget; echo GET stock:widget; echo MULTI; echo DECR stock:widget; echo RPUSH orders order:1; echo EXEC; } | redis-cli`"
checks:
  - name: the stock dropped by one
    run: redis-cli GET stock:widget
    expect: "2"
  - name: the order was recorded
    run: redis-cli LRANGE orders 0 -1
    expect: order:1
solution: |
  { echo WATCH stock:widget; echo GET stock:widget; echo MULTI; echo DECR stock:widget; echo RPUSH orders order:1; echo EXEC; } | redis-cli
```
