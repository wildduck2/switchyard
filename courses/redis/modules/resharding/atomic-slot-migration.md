---
id: atomic-slot-migration
title: Atomic slot migration
summary: "Redis 8.4 moves slots a new way. The target pulls them like a replica pulls a primary: a snapshot of the slots' keys, then the writes that arrived meanwhile, and a handoff that pauses writes for milliseconds. The source serves every command until then, so clients see no ASK and no TRYAGAIN. Start, watch and cancel migrations with CLUSTER MIGRATION, see the hidden keys, the SYNCSLOTS connections and the background trim, and clean stray keys with TRIMSLOTS."
minutes: 40
objectives:
  - Explain how an atomic slot migration moves slots, and what clients see during one
  - Start a migration with CLUSTER MIGRATION IMPORT, and follow it with STATUS on both nodes
  - Cancel a migration, and read what each node reports
  - Remove keys of slots a node doesn't serve with TRIMSLOTS, and say what CLUSTER SYNCSLOTS is for
sources:
  - title: "CLUSTER MIGRATION"
    url: https://redis.io/docs/latest/commands/cluster-migration/
  - title: "Scale with Redis Cluster"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/scaling/
---

## Why a new way

The six-step move of the last lesson works key by key, and clients pay for it while it runs: `ASK` for every moved or new key, `TRYAGAIN` for multi-key commands whose keys are split, and a slot whose keys are spread over two nodes for as long as the move lasts. A big key blocks both nodes while `MIGRATE` copies it.

**Atomic slot migration**, new in Redis 8.4, moves whole slots the way replication copies a whole dataset:

1. The target connects to the source and asks for the slots.
2. The source forks, and streams a snapshot of the slots' keys over a second connection, its RDB channel, while it buffers every write to those slots made in the meantime.
3. Once the target has loaded the snapshot, the source streams it the buffered writes, then the new ones as they come.
4. When the target is nearly caught up, the source pauses writes to the slots, sends the rest, and the target takes the slots over, with a new config epoch.
5. The source deletes its copy of the keys in the background.

Until step 4, the source owns the slots and serves every command on them, reads and writes. The target hides the keys it's importing. Clients never see the move.

## A migration

Start a cluster, and put 100000 keys tagged `{big}` into slot 6392, on 7001. `--pipe` sends them all in one stream:

```console runnable
$ rlab stop

$ rlab cluster 3
cluster 7000-7002: 3 primaries, replicas for each: 0

$ redis-cli -p 7000 CLUSTER KEYSLOT '{big}'
(integer) 6392

$ seq 1 100000 | awk '{ print "SET {big}:" $1 " x" }' | redis-cli -p 7001 --pipe
All data transferred. Waiting for the last reply...
Last reply received from server.
errors: 0, replies: 100000

$ redis-cli -p 7001 CLUSTER COUNTKEYSINSLOT 6392
(integer) 100000
```

A migration is started on the target, with `CLUSTER MIGRATION IMPORT` and one or more ranges of slots, first and last. It answers a task ID. Move slot 6392 to 7002, and wait for the task to finish:

```console runnable
$ t=$(redis-cli -p 7002 CLUSTER MIGRATION IMPORT 6392 6392); echo $t
281b385d1da556e5863533a3d0d74b54351a278b

$ for i in $(seq 150); do redis-cli -p 7002 CLUSTER MIGRATION STATUS ID $t | grep -qx completed && break; sleep 0.2; done

$ redis-cli -p 7002 CLUSTER MIGRATION STATUS ID $t | paste - -
id	281b385d1da556e5863533a3d0d74b54351a278b
slots	6392-6392
source	7a5c9087f6a4eff9ec5789cd0238d93fa45ff532
dest	d20eee6094e2b77b43bf5f1bfcd6302e7305fe47
operation	import
state	completed
last_error	
retries	0
create_time	1794616426175
start_time	1794616426175
end_time	1794616426225
write_pause_ms	0

$ redis-cli -p 7001 CLUSTER MIGRATION STATUS ALL | paste - -
id	281b385d1da556e5863533a3d0d74b54351a278b
slots	6392-6392
source	7a5c9087f6a4eff9ec5789cd0238d93fa45ff532
dest	d20eee6094e2b77b43bf5f1bfcd6302e7305fe47
operation	migrate
state	completed
last_error	
retries	0
create_time	1794616426176
start_time	1794616426176
end_time	1794616426227
write_pause_ms	2
```

`STATUS` lists a task's fields, one per line, so `paste - -` pairs each name with its value. Both nodes keep a record of the task under the same ID: `operation` is `import` on the target and `migrate` on the source. `state` is `completed`, `last_error` is empty, and `retries` counts the times the target started again after a failure. The times are Unix milliseconds. `write_pause_ms`, on the source, is how long writes to the slots were paused for the handoff: a few milliseconds.

```console runnable
$ redis-cli -p 7002 CLUSTER COUNTKEYSINSLOT 6392
(integer) 100000

$ for i in $(seq 50); do [ "$(redis-cli -p 7001 DBSIZE)" = 0 ] && break; sleep 0.2; done; redis-cli -p 7001 DBSIZE
(integer) 0

$ redis-cli -p 7001 GET '{big}:1'
(error) MOVED 6392 127.0.0.1:7002

$ grep -E 'task|trim|handoff|BGSAVE|STREAM-EOF' /var/lib/rlab/7001/log | grep -v '<' | cut -d ' ' -f 5-
00:33:46.176 * Migrate task 281b385d1da556e5863533a3d0d74b54351a278b created: src=7a5c9087f6a4eff9ec5789cd0238d93fa45ff532, dest=d20eee6094e2b77b43bf5f1bfcd6302e7305fe47, slots=6392-6392
00:33:46.176 * Migrate task 281b385d1da556e5863533a3d0d74b54351a278b started for slots: 6392-6392, destination address: 127.0.0.1:7002, (number of keys at start: 100000)
00:33:46.176 * Starting BGSAVE for SYNC with target: slot migration destination socket (rdb-channel)
00:33:46.225 * The applied offset lag 0 is less than the threshold 1048576, pausing writes for slot handoff
00:33:46.225 * Migrate task 281b385d1da556e5863533a3d0d74b54351a278b preparing to handoff for slots: 6392-6392
00:33:46.225 * Slot migration command stream drained, sending STREAM-EOF to the destination
00:33:46.227 * Migrate task 281b385d1da556e5863533a3d0d74b54351a278b completed for slots: 6392-6392 (migrated 100000 keys)
00:33:46.230 * Background trim started for slots: 6392-6392 to trim 100000 keys.
```

The source's log tells the whole story: the task created, a fork streaming the snapshot to the target's socket, writes paused for the handoff once the target lagged by less than a threshold, the command stream drained, the task completed, and a background trim of the keys left behind. The source then answers `MOVED` for the slot.

## Watching one in progress

That took a fraction of a second. To see a migration while it runs, slow the snapshot down. `rdb-key-save-delay` makes a fork wait that many microseconds after each key it writes. It exists for tests, and has no place on a real server. Move the slot back to 7001, with 7002's snapshot slowed:

```console runnable
$ redis-cli -p 7002 CONFIG SET rdb-key-save-delay 20
OK

$ t=$(redis-cli -p 7001 CLUSTER MIGRATION IMPORT 6392 6392); sleep 0.5

$ redis-cli -p 7001 CLUSTER MIGRATION STATUS ID $t | paste - - | grep state
state	accumulate-buffer

$ redis-cli -p 7002 CLUSTER MIGRATION STATUS ID $t | paste - - | grep state
state	send-bulk-and-stream

$ redis-cli -p 7002 GET '{big}:1'
"x"

$ redis-cli -p 7002 SET '{big}:new' y
OK

$ printf 'ASKING\nGET {big}:1\n' | redis-cli -p 7001
OK
(error) MOVED 6392 127.0.0.1:7002

$ echo "DBSIZE $(redis-cli -p 7001 DBSIZE), SCAN $(redis-cli -p 7001 --scan | wc -l), INFO $(redis-cli -p 7001 INFO keyspace | tr -d '\r' | grep -o 'keys=[0-9]*')"
DBSIZE 0, SCAN 0, INFO keys=4329

$ redis-cli -p 7002 CLIENT LIST | grep -o 'cmd=cluster|syncslots'
cmd=cluster|syncslots
cmd=cluster|syncslots

$ redis-cli -p 7001 CLUSTER INFO | grep active_tasks
cluster_slot_migration_active_tasks:1
```

- The target's state is `accumulate-buffer`, loading the snapshot while it holds the stream that follows, and the source's is `send-bulk-and-stream`.
- The source, 7002, still served the read and took a new key. No `ASK`.
- The target, 7001, answers `MOVED` back to 7002 even after `ASKING`: during an atomic migration it serves nothing in those slots.
- The target already holds thousands of the keys. `INFO keyspace` counts them, but `DBSIZE` and `SCAN` leave out keys in slots the node doesn't serve yet, and so do `KEYS`, `RANDOMKEY`, `CLUSTER GETKEYSINSLOT` and `CLUSTER COUNTKEYSINSLOT`, while an import or a trim runs. Applications never see half a slot.
- The source has two connections from the target running `CLUSTER SYNCSLOTS`: the main one and the RDB channel.

## Cancelling

`CLUSTER MIGRATION CANCEL ID`, or `CANCEL ALL`, stops tasks. It answers the number it cancelled:

```console runnable
$ redis-cli -p 7001 CLUSTER MIGRATION CANCEL ID $t
(integer) 1

$ sleep 0.5; redis-cli -p 7001 CLUSTER MIGRATION STATUS ID $t | paste - - | grep -E 'state|last_error'
state	canceled
last_error	Cancelled due to user request (state: accumulate-buffer, rdb_channel_state: rdbchannel-transfer)

$ redis-cli -p 7002 CLUSTER MIGRATION STATUS ID $t | paste - - | grep -E 'state|last_error'
state	failed
last_error	Main and RDB channel clients are disconnected. (state: send-bulk-and-stream, rdb_channel_state: rdbchannel-transfer)

$ redis-cli -p 7002 CONFIG SET rdb-key-save-delay 0
OK

$ for i in $(seq 50); do [ "$(redis-cli -p 7001 INFO keyspace | tr -d '\r' | grep -c 'keys=')" = 0 ] && break; sleep 0.2; done; redis-cli -p 7001 INFO keyspace
# Keyspace

$ redis-cli -p 7002 CLUSTER COUNTKEYSINSLOT 6392
(integer) 100001

$ redis-cli -p 7001 CLUSTER MIGRATION CANCEL ALL
(integer) 0
```

The target, where it was cancelled, says `canceled`. The source, whose connections were closed under it, says `failed`, with the reason. Cancelling on the source alone doesn't stop the target, which keeps retrying until it's cancelled too. The target threw away the keys it had loaded, in the background, and 7002 still holds all 100001, including the one written during the move. The second `CANCEL ALL` found nothing to cancel.

`IMPORT` refuses ranges it can't run as one task:

```console runnable
$ redis-cli -p 7002 CLUSTER MIGRATION IMPORT 6392 6392
(error) ERR this node is already the owner of the slot range

$ redis-cli -p 7000 CLUSTER MIGRATION IMPORT 6392 6392 10000 10000
(error) ERR slots belong to different source nodes
```

A node can't import slots it already serves, and one task moves slots from one source only: 6392 is on 7002, and 10000 on 7001. A node runs one migration task at a time, and refuses a second with `another ASM task is already in progress`.

## SYNCSLOTS and TRIMSLOTS

`CLUSTER SYNCSLOTS` is the protocol between the two nodes: the target's request, the end of the snapshot and of the stream, acknowledgements. You never send it yourself. `COMMAND DOCS` says so:

```console runnable
$ redis-cli -p 7000 COMMAND DOCS 'cluster|syncslots' | sed -n 3p
Internal command for atomic slot migration protocol between cluster nodes.

$ redis-cli -p 7000 COMMAND DOCS trimslots | sed -n 3p
Trim the keys that belong to specified slots.
```

`TRIMSLOTS RANGES <count> <first> <last> ...` deletes, in the background, every key the node holds in the given slots, which must be slots it doesn't serve. A migration's source uses the same trim. Stray keys can also come from elsewhere: here, `DEBUG POPULATE`, which creates keys with no regard for slots:

```console runnable
$ redis-cli -p 7000 DEBUG POPULATE 6 stray
OK

$ echo "DBSIZE $(redis-cli -p 7000 DBSIZE), SCAN: $(redis-cli -p 7000 --scan | paste -sd ' ')"
DBSIZE 6, SCAN: stray:3 stray:2

$ for k in 0 1 2 3 4 5; do echo "stray:$k $(redis-cli -p 7000 CLUSTER KEYSLOT stray:$k)"; done
stray:0 13097
stray:1 8968
stray:2 4971
stray:3 842
stray:4 13229
stray:5 9100

$ redis-cli -p 7000 TRIMSLOTS RANGES 1 0 100
(error) ERR the slot 0 is served by this node

$ redis-cli -p 7000 TRIMSLOTS RANGES 2 5461 10922 10923 16383
OK

$ for i in $(seq 50); do [ "$(redis-cli -p 7000 DBSIZE)" = 2 ] && break; sleep 0.1; done; redis-cli -p 7000 DBSIZE
(integer) 2

$ grep 'trim started' /var/lib/rlab/7000/log | tail -1 | cut -d ' ' -f 5-
00:33:47.468 * Background trim started for slots: 5461-16383 to trim 4 keys.
```

Four of the six keys landed in slots 7000 doesn't serve. `SCAN` already hid them, but `DBSIZE` still counted them, and they took memory. `TRIMSLOTS` refused a range with slots 7000 serves, and deleted the four in the others.

## Settings

```console runnable
$ redis-cli -p 7000 CONFIG GET 'cluster-slot-migration*'
1) "cluster-slot-migration-handoff-max-lag-bytes"
2) "1048576"
3) "cluster-slot-migration-write-pause-timeout"
4) "10000"

$ rlab stop
```

- `cluster-slot-migration-handoff-max-lag-bytes`, 1 MB by default: once the target is behind by less than this, the source pauses writes and hands the slots over. Higher starts the handoff sooner, with a longer pause; lower makes the pause shorter, but harder to reach under a steady stream of writes.
- `cluster-slot-migration-write-pause-timeout`, 10 seconds by default: the longest the source pauses writes. If the target hasn't taken the slots over by then, the source counts the migration as failed, and resumes writes.

`redis-cli --cluster reshard` and `rebalance` start these tasks for you, as the last lesson showed, and `CLUSTER INFO`'s `cluster_slot_migration_` fields count the tasks and trims a node runs.

```quiz
id: asm-what
question: "How does an atomic slot migration copy a slot's keys to the target?"
options:
  - "MIGRATE, key by key, as redis-cli always did"
  - text: "Like replication: a snapshot of the slots' keys from a fork, then the writes made meanwhile, then a short write pause for the handoff"
    correct: true
  - "The target reads the source's RDB file from disk"
  - "Each client copies the keys it reads"
explain: "The source buffers writes to the slots while the snapshot streams, then sends them."
```

```quiz
id: asm-clients
question: "During an atomic slot migration, what do clients get for a key of the moving slot?"
options:
  - "ASK for keys already copied"
  - "TRYAGAIN for multi-key commands"
  - text: "Normal replies from the source, which serves every command until the handoff"
    correct: true
  - "MOVED to the target from the start"
explain: "The target serves nothing in those slots, even after ASKING, until it takes them over."
```

```quiz
id: asm-start
question: "Where is a migration started, and with what?"
options:
  - "On the source, with CLUSTER MIGRATION EXPORT"
  - text: "On the target, with CLUSTER MIGRATION IMPORT and slot ranges"
    correct: true
  - "On any node, with CLUSTER SETSLOT"
  - "With CLUSTER SYNCSLOTS, sent by hand"
explain: "It answers a task ID, which STATUS and CANCEL take."
```

```quiz
id: asm-hidden
question: "While a node imports slots, DBSIZE says 0 but INFO keyspace counts thousands of keys. Why?"
options:
  - "INFO keyspace is out of date"
  - text: "DBSIZE, SCAN, KEYS and the like leave out keys in slots the node doesn't serve yet; INFO keyspace counts every key"
    correct: true
  - "The keys are on disk only"
  - "The import failed"
explain: "Applications never see half a slot."
```

```quiz
id: asm-cancel
question: "You cancel a running migration on the target. What do the two nodes report?"
options:
  - "Both: completed"
  - text: "The target: canceled; the source: failed, since its connections were closed"
    correct: true
  - "Both: canceled"
  - "The source keeps migrating"
explain: "Cancelling on the source alone doesn't stop the target, which retries until it's cancelled too."
```

```quiz
id: asm-one-source
question: "On 7000, you run CLUSTER MIGRATION IMPORT with a slot of 7001 and a slot of 7002. What happens?"
options:
  - "Two tasks start"
  - text: "It's refused: one task moves slots from one source"
    correct: true
  - "Only the first range moves"
  - "7000 imports both, one after the other"
explain: "A node also runs only one migration task at a time."
```

```quiz
id: asm-trimslots
question: "What does TRIMSLOTS RANGES 1 5461 10922 do on a node?"
options:
  - "Moves slots 5461 to 10922 away"
  - text: "Deletes, in the background, every key the node holds in those slots, which it must not serve"
    correct: true
  - "Counts the keys in those slots"
  - "Deletes the slots from the cluster"
explain: "A migration's source trims the same way after the handoff."
```

```quiz
id: asm-handoff
question: "What does cluster-slot-migration-write-pause-timeout limit?"
options:
  - "The time a snapshot may take"
  - text: "How long the source pauses writes for the handoff, before it counts the migration as failed and resumes"
    correct: true
  - "The time between retries"
  - "How long the target hides keys"
explain: "The pause starts once the target lags by less than cluster-slot-migration-handoff-max-lag-bytes."
```

```task
id: asm-import
title: Import a slot
goal: |
  A three-primary cluster runs on 7000 to 7002, and slot 6392 on 7001 holds 1000 keys tagged `{big}`. Move the slot to 7000 with an atomic slot migration, and let it finish.
setup: |
  rlab stop > /dev/null 2>&1
  rlab cluster 3 > /dev/null
  seq 1 1000 | awk '{ print "SET {big}:" $1 " x" }' | redis-cli -p 7001 --pipe > /dev/null
hints:
  - "`CLUSTER MIGRATION IMPORT <first> <last>` runs on the node the slots go to."
  - "`CLUSTER MIGRATION STATUS ALL` shows whether it's `completed`."
checks:
  - name: 7000 serves the slot with its keys
    run: "redis-cli -p 7000 CLUSTER COUNTKEYSINSLOT 6392"
    expect: "1000"
    within: 15
  - name: the migration completed
    run: "redis-cli -p 7000 CLUSTER MIGRATION STATUS ALL | paste - - | grep -c 'state.completed'"
    expect: "1"
solution: |
  redis-cli -p 7000 CLUSTER MIGRATION IMPORT 6392 6392
```

```task
id: asm-trim
title: Clean up stray keys
goal: |
  Someone ran `DEBUG POPULATE` on 7000, in a three-primary cluster on 7000 to 7002, and left keys on it in slots it doesn't serve. Delete every key 7000 holds outside its own slots, 0 to 5460, without touching the keys in them.
setup: |
  rlab stop > /dev/null 2>&1
  rlab cluster 3 > /dev/null
  redis-cli -p 7000 DEBUG POPULATE 20 stray > /dev/null
  redis-cli -p 7000 --scan | wc -l | tr -d ' ' > /tmp/asm-trim-own
hints:
  - "`DBSIZE` counts the strays, `SCAN` doesn't."
  - "`TRIMSLOTS RANGES 1 5461 16383` covers every slot after 7000's."
checks:
  - name: only 7000's own keys are left
    run: '[ "$(redis-cli -p 7000 DBSIZE)" = "$(cat /tmp/asm-trim-own)" ] && [ "$(cat /tmp/asm-trim-own)" -gt 0 ] && echo clean'
    expect: clean
    within: 10
solution: |
  redis-cli -p 7000 TRIMSLOTS RANGES 1 5461 16383
```
