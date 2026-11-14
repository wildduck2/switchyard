---
id: moved-and-ask
title: MOVED and ASK
summary: "A cluster node never forwards a command: it answers with a redirect. Read MOVED, which says a slot lives on another primary, and follow it by hand and with redis-cli -c. Then move a slot halfway and meet ASK, which sends one command to the node a slot is moving to, with ASKING in front of it. See TRYAGAIN for a multi-key command whose keys are split by the move, and RESTORE-ASKING, the RESTORE that MIGRATE uses to write into a slot that's still moving."
minutes: 40
objectives:
  - Read a MOVED reply, follow it by hand and with redis-cli -c, and say what a client should remember from it
  - Explain the MIGRATING and IMPORTING states of a slot, and which node answers for a key during a move
  - Follow an ASK reply with ASKING, and explain why ASKING lasts one command and why a client must not remember an ASK
  - Explain TRYAGAIN, and the RESTORE-ASKING that MIGRATE sends
sources:
  - title: "Redis cluster specification: MOVED and ASK redirection"
    url: https://redis.io/docs/latest/operate/oss_and_stack/reference/cluster-spec/
  - title: "ASKING"
    url: https://redis.io/docs/latest/commands/asking/
  - title: "RESTORE-ASKING"
    url: https://redis.io/docs/latest/commands/restore-asking/
  - title: "Scale with Redis Cluster: redis-cli -c"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/scaling/
---

## MOVED

Start a cluster of three primaries with a replica each, and send a command to the wrong primary:

```console runnable
$ rlab stop

$ rlab cluster 3 1
cluster 7000-7005: 3 primaries, replicas for each: 1

$ redis-cli -p 7000 CLUSTER KEYSLOT user:1
(integer) 10778

$ redis-cli -p 7000 SET user:1 Tara
(error) MOVED 10778 127.0.0.1:7001
```

7000 doesn't serve slot 10778, so it doesn't run the command, and it doesn't pass it on either. It answers `MOVED`, with the slot and the address of the primary that serves it, as far as 7000 knows. A cluster node never forwards a command: the client has to send it again, to that address:

```console runnable
$ redis-cli -p 7001 SET user:1 Tara
OK

$ redis-cli -p 7001 GET user:1
"Tara"
```

A `MOVED` means the slot belongs to that primary from now on. A client should remember it: the next command for slot 10778 goes straight to 7001. Most clients go further, and reload the whole slot table with `CLUSTER SHARDS` after a `MOVED`, since slots usually move many at a time. Once a client's table matches the cluster's, it sends every command to the right primary the first time, with no proxy in between.

If the cluster changes again before the client retries, the node it retries on answers `MOVED` once more, so a client can always catch up, one redirect at a time.

## redis-cli -c

Plain `redis-cli` shows a `MOVED` as an error. `-c` makes it a cluster client, which follows `MOVED` and `ASK` replies itself:

```console runnable
$ redis-cli -c -p 7000 GET user:1
"Tara"

$ printf 'GET user:1\nSET user:3 Ali\nSET user:4 Mia\nGET user:3\n' | redis-cli -c -p 7000
-> Redirected to slot [10778] located at 127.0.0.1:7001
"Tara"
-> Redirected to slot [2648] located at 127.0.0.1:7000
OK
-> Redirected to slot [15039] located at 127.0.0.1:7002
OK
-> Redirected to slot [2648] located at 127.0.0.1:7000
"Ali"
```

With the command given as arguments, redis-cli followed the `MOVED` without a word. In a session, it prints a `-> Redirected to slot` line for each one it follows. It keeps no slot table: it stays connected to whichever node it was sent to last, and gets redirected again whenever the next key is elsewhere. `GET user:1` went to 7001, then `SET user:3` back to 7000, then `SET user:4` to 7002, and `GET user:3` back to 7000. That's fine for a terminal, not for an application. The next lesson shows a client that keeps the table.

## A slot on the move

Moving a slot from one primary to another takes several steps, during which its keys are on both: the ones already moved on the new primary, the rest on the old one. The [[resharding]] module, later in this part, does it with the tools. Here, do the first step by hand, so you can see what clients meet in the middle of a move. Put two keys with the hash tag `{cart:7}` into slot 9546, served by 7001:

```console runnable
$ s=$(redis-cli -p 7000 CLUSTER KEYSLOT '{cart:7}'); echo $s
9546

$ redis-cli -c -p 7000 SET '{cart:7}:a' lamp
OK

$ redis-cli -c -p 7000 SET '{cart:7}:b' desk
OK
```

The move starts by marking the slot on both nodes with `CLUSTER SETSLOT`: `IMPORTING` on the node it moves to, 7002, naming the node it comes from, then `MIGRATING` on the node it leaves, 7001, naming the node it goes to:

```console runnable
$ src=$(redis-cli -p 7001 CLUSTER MYID); dst=$(redis-cli -p 7002 CLUSTER MYID)

$ redis-cli -p 7002 CLUSTER SETSLOT $s IMPORTING $src
OK

$ redis-cli -p 7001 CLUSTER SETSLOT $s MIGRATING $dst
OK

$ redis-cli -p 7001 CLUSTER NODES | grep myself | cut -d ' ' -f 9-
5461-10922 [9546->-6ae245bdd4f072083814a91622664b2bcd4e26f3]

$ redis-cli -p 7002 CLUSTER NODES | grep myself | cut -d ' ' -f 9-
10923-16383 [9546-<-4a5a4c0f12b4e496f5cb49301a34b2d6e0171588]
```

`CLUSTER NODES` shows the states after the slot ranges: `[9546->-ID]` on 7001, migrating to 7002's ID, and `[9546-<-ID]` on 7002, importing from 7001's. 7001 still serves the slot, and every other node still sends it there.

## ASK

7001 answers for the keys it still has. For a key it doesn't have, the key may already be on 7002, so it answers `ASK`:

```console runnable
$ redis-cli -p 7001 GET '{cart:7}:a'
"lamp"

$ redis-cli -p 7001 GET '{cart:7}:c'
(error) ASK 9546 127.0.0.1:7002

$ redis-cli -p 7001 SET '{cart:7}:c' chair
(error) ASK 9546 127.0.0.1:7002
```

`ASK` has the same shape as `MOVED`: the slot and an address. A new key goes to 7002 as well, so that once the move is over, every key of the slot is there. Send the command to 7002, and it refuses too:

```console runnable
$ redis-cli -p 7002 GET '{cart:7}:c'
(error) MOVED 9546 127.0.0.1:7001
```

7002 doesn't serve slot 9546 yet, so it sends the client back to 7001 with a `MOVED`. To be served, the client has to send `ASKING` first, on the same connection. Pipe the commands through one redis-cli, so they share a connection:

```console runnable
$ printf 'ASKING\nSET {cart:7}:c chair\nGET {cart:7}:c\n' | redis-cli -p 7002
OK
OK
(error) MOVED 9546 127.0.0.1:7001

$ printf 'ASKING\nGET {cart:7}:c\n' | redis-cli -p 7002
OK
"chair"
```

`ASKING` sets a flag on the connection that lets the next command, and only that one, run on a slot that's being imported. The `SET` used it up, so the `GET` after it was sent back to 7001. That's what makes the move safe: a client only reaches 7002 for a key after 7001 said it doesn't have it.

For a client, the rules for `ASK` are:

- Send `ASKING`, then the command, to the address in the reply.
- Don't change the slot table: the next command for the slot goes to 7001 again, since its key may well still be there.
- Only a `MOVED`, once the move is over, means the slot now lives on 7002.

A transaction gets the same treatment. One `ASKING` before `MULTI` covers the whole transaction. Without it, a redirect while the commands are queued aborts the transaction at `EXEC`:

```console runnable
$ printf 'ASKING\nMULTI\nSET {cart:7}:e mat\nGET {cart:7}:e\nEXEC\n' | redis-cli -p 7002
OK
OK
QUEUED
QUEUED
1) OK
2) "mat"

$ printf 'MULTI\nSET {cart:7}:f vase\nEXEC\n' | redis-cli -p 7002
OK
(error) MOVED 9546 127.0.0.1:7001
(error) EXECABORT Transaction discarded because of previous errors.
```

`redis-cli -c` follows `ASK` too, sending `ASKING` itself. Ask 7000, which sends it to 7001, which sends it on to 7002:

```console runnable
$ redis-cli -c -p 7000 GET '{cart:7}:c'
"chair"
```

## MIGRATE and RESTORE-ASKING

The tools move keys with `MIGRATE`, which the [[keys-and-the-keyspace]] module showed: it dumps a key, restores it on the other node, and deletes it here. Move `{cart:7}:a`:

```console runnable
$ redis-cli -p 7001 MIGRATE 127.0.0.1 7002 '{cart:7}:a' 0 5000
OK

$ redis-cli -p 7002 INFO commandstats | grep restore
cmdstat_restore-asking:calls=1,usec=10,usec_per_call=10.00,rejected_calls=0,failed_calls=0

$ redis-cli -p 7001 EXISTS '{cart:7}:a'
(error) ASK 9546 127.0.0.1:7002
```

7002 counted one `RESTORE-ASKING` call. A plain `RESTORE` would have been sent back with a `MOVED`, like any command on a slot 7002 doesn't serve yet. `RESTORE-ASKING` is `RESTORE` with the `ASKING` flag built in, so `MIGRATE` needs no second command. Even `EXISTS` on 7001 now answers `ASK`: for a key it doesn't have, 7001 can't tell whether 7002 has it.

## TRYAGAIN

A command with several keys needs all of them on one node. `{cart:7}:a` is on 7002 now, and `{cart:7}:b` still on 7001:

```console runnable
$ redis-cli -p 7001 MGET '{cart:7}:a' '{cart:7}:b'
(error) TRYAGAIN Multiple keys request during rehashing of slot

$ printf 'ASKING\nMGET {cart:7}:a {cart:7}:b\n' | redis-cli -p 7002
OK
(error) TRYAGAIN Multiple keys request during rehashing of slot

$ printf 'ASKING\nMGET {cart:7}:a {cart:7}:e\n' | redis-cli -p 7002
OK
1) "lamp"
2) "mat"

$ printf 'ASKING\nMSET {cart:7}:g 1 {cart:7}:h 2\n' | redis-cli -p 7002
OK
(error) TRYAGAIN Multiple keys request during rehashing of slot
```

Neither node has both keys, so both answer `TRYAGAIN`. A multi-key command keeps working during a move only when every key it names already exists on one of the two nodes: `{cart:7}:a` and `{cart:7}:e` are both on 7002. New keys count as missing, so the `MSET` was refused too. A client that gets `TRYAGAIN` waits a moment and retries, or reports the error, and the command works again once the move is over.

## The end of the move

Move `{cart:7}:b` by hand, the way `MIGRATE` does, with `DUMP` and `RESTORE-ASKING`:

```console runnable
$ redis-cli -p 7001 --raw DUMP '{cart:7}:b' | head -c -1 > ~/b.dump

$ redis-cli -p 7002 -x RESTORE '{cart:7}:b' 0 < ~/b.dump
(error) MOVED 9546 127.0.0.1:7001

$ redis-cli -p 7002 -x RESTORE-ASKING '{cart:7}:b' 0 < ~/b.dump
OK

$ redis-cli -p 7001 DEL '{cart:7}:b'
(integer) 1

$ rm ~/b.dump

$ redis-cli -p 7001 CLUSTER COUNTKEYSINSLOT $s
(integer) 0

$ redis-cli -p 7002 CLUSTER COUNTKEYSINSLOT $s
(integer) 4
```

The plain `RESTORE` was sent back to 7001. The docs list `RESTORE-ASKING` as an internal command, but redis-cli can send it like any other. 7001 has no key left in the slot. The last step gives the slot to 7002, with `CLUSTER SETSLOT ... NODE` on every primary, 7002 first: if 7001 let go first, it would send clients to a 7002 that doesn't own the slot yet, and 7002 would send them back:

```console runnable
$ for p in 7002 7001 7000; do redis-cli -p $p CLUSTER SETSLOT $s NODE $dst; done
OK
OK
OK

$ redis-cli -p 7001 GET '{cart:7}:c'
(error) MOVED 9546 127.0.0.1:7002

$ redis-cli -p 7002 GET '{cart:7}:c'
"chair"

$ rlab stop
```

7001 now answers `MOVED`, and a client that gets it remembers that slot 9546 lives on 7002. The [[resharding]] module, later in this part, runs all these steps for whole ranges of slots with `redis-cli --cluster reshard`, and shows the atomic slot migration of Redis 8.4, which moves slots another way.

```quiz
id: ma-moved
question: "GET user:1 sent to 7000 gets MOVED 10778 127.0.0.1:7001. What should a client do?"
options:
  - "Wait, and send it to 7000 again"
  - text: "Send it to 7001, and remember that slot 10778 lives there, or reload the whole slot table"
    correct: true
  - "Send ASKING to 7001 first"
  - "Report the error: the key doesn't exist"
explain: "A MOVED is permanent. Slots usually move many at a time, so most clients reload the table."
```

```quiz
id: ma-forward
question: "A primary gets a command for a slot it doesn't serve. What does it do?"
options:
  - "Forwards it to the right primary, and returns the reply"
  - text: "Answers with a redirect, and leaves it to the client to send the command again"
    correct: true
  - "Runs it on its own copy"
  - "Closes the connection"
explain: "Nodes never proxy. That keeps them simple, and a client with a correct table never needs a redirect."
```

```quiz
id: ma-dash-c
question: "How does redis-cli -c choose the node for the next command?"
options:
  - "It computes the slot, and looks it up in its slot table"
  - text: "It sends it to the node it was last redirected to, and follows another redirect if the key is elsewhere"
    correct: true
  - "It always starts from the node in -p"
  - "It sends it to every node"
explain: "redis-cli keeps no table. Applications use a client that does."
```

```quiz
id: ma-states
question: "Slot 9546 is moving from 7001 to 7002. How is it marked?"
options:
  - text: "MIGRATING on 7001, naming 7002, and IMPORTING on 7002, naming 7001"
    correct: true
  - "IMPORTING on 7001, and MIGRATING on 7002"
  - "MOVING on every primary"
  - "It has no primary until the move is over"
explain: "CLUSTER NODES shows them as [9546->-ID] and [9546-<-ID]. Until the move ends, every other node still sends the slot to 7001."
```

```quiz
id: ma-new-key
question: "During that move, a client sends SET for a new key of slot 9546 to 7001. What happens?"
options:
  - "7001 stores it"
  - text: "7001 answers ASK, pointing at 7002"
    correct: true
  - "7001 answers MOVED, pointing at 7002"
  - "7001 answers TRYAGAIN"
explain: "New keys go to the node the slot is moving to, so that the source only ever loses keys."
```

```quiz
id: ma-asking-once
question: "On 7002, during the move, you pipe ASKING, then SET {cart:7}:c chair, then GET {cart:7}:c. What does the GET get?"
options:
  - "chair"
  - text: "MOVED 9546 127.0.0.1:7001: ASKING covered only the SET"
    correct: true
  - "ASK 9546 127.0.0.1:7001"
  - "An error: ASKING was already used"
explain: "ASKING sets a one-time flag on the connection. Only a transaction keeps it, from MULTI to EXEC."
```

```quiz
id: ma-no-remember
question: "Why must a client not update its slot table after an ASK?"
options:
  - "ASK replies carry no address"
  - text: "The next key of that slot may still be on the source node, which has to be asked first"
    correct: true
  - "The table can only change after a restart"
  - "ASK is only sent to redis-cli"
explain: "Once the move is over, the source answers MOVED, and that's when the table changes."
```

```quiz
id: ma-tryagain
question: "During a move, MGET names two keys of the slot, one still on the source and one already on the target. What do the two nodes answer?"
options:
  - "The source returns one value and nil"
  - text: "TRYAGAIN, both of them: neither node has both keys"
    correct: true
  - "The source answers ASK, and the target serves it"
  - "CROSSSLOT"
explain: "The client can retry a moment later. Once the move is over, the command works again."
```

```quiz
id: ma-restore-asking
question: "Why does MIGRATE use RESTORE-ASKING to write the key on the target?"
options:
  - "RESTORE-ASKING is faster"
  - text: "The target doesn't serve the slot yet, so a plain RESTORE would be sent back with MOVED"
    correct: true
  - "RESTORE can't take a TTL"
  - "RESTORE-ASKING also deletes the key on the source"
explain: "It's RESTORE with the ASKING flag built in. The docs list it as an internal command."
```

```task
id: ma-new-key-task
title: A new key during a move
goal: |
  Slot 9546, which holds the keys tagged `{cart:7}`, is being moved from 7001 to 7002 in a three-primary cluster on 7000 to 7002. Set the new key `{cart:7}:c` to `chair`, on the node where it belongs during the move.
setup: |
  rlab stop > /dev/null 2>&1
  rlab cluster 3 > /dev/null
  redis-cli -c -p 7000 SET '{cart:7}:a' lamp > /dev/null
  redis-cli -c -p 7000 SET '{cart:7}:b' desk > /dev/null
  redis-cli -p 7002 CLUSTER SETSLOT 9546 IMPORTING $(redis-cli -p 7001 CLUSTER MYID) > /dev/null
  redis-cli -p 7001 CLUSTER SETSLOT 9546 MIGRATING $(redis-cli -p 7002 CLUSTER MYID) > /dev/null
hints:
  - "Send the `SET` to 7001, and read its answer."
  - "`redis-cli -c` follows the redirect for you. By hand, pipe `ASKING` and the `SET` into one redis-cli on 7002."
checks:
  - name: the key is on 7002, and only the old keys on 7001
    run: 'echo "$(redis-cli -p 7001 CLUSTER COUNTKEYSINSLOT 9546) $(printf "ASKING\nGET {cart:7}:c\n" | redis-cli -p 7002 | tail -1)"'
    expect: 2 chair
solution: |
  redis-cli -c -p 7001 SET '{cart:7}:c' chair
```

```task
id: ma-move-key
title: Move one key
goal: |
  Slot 9546 is being moved from 7001 to 7002, as in the last task. Move the key `{cart:7}:a`, with its value, from 7001 to 7002, and leave the slot's move in progress.
setup: |
  rlab stop > /dev/null 2>&1
  rlab cluster 3 > /dev/null
  redis-cli -c -p 7000 SET '{cart:7}:a' lamp > /dev/null
  redis-cli -c -p 7000 SET '{cart:7}:b' desk > /dev/null
  redis-cli -p 7002 CLUSTER SETSLOT 9546 IMPORTING $(redis-cli -p 7001 CLUSTER MYID) > /dev/null
  redis-cli -p 7001 CLUSTER SETSLOT 9546 MIGRATING $(redis-cli -p 7002 CLUSTER MYID) > /dev/null
hints:
  - "`MIGRATE host port key 0 timeout`, sent to 7001, moves one key."
checks:
  - name: the key is on 7002, and gone from 7001
    run: 'echo "$(redis-cli -p 7001 CLUSTER COUNTKEYSINSLOT 9546) $(printf "ASKING\nGET {cart:7}:a\n" | redis-cli -p 7002 | tail -1)"'
    expect: 1 lamp
  - name: the slot is still moving
    run: "redis-cli -p 7001 CLUSTER NODES | grep myself | grep -c -- '->-'"
    expect: "1"
solution: |
  redis-cli -p 7001 MIGRATE 127.0.0.1 7002 '{cart:7}:a' 0 5000
```
