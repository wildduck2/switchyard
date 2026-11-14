---
id: slots-and-hash-tags
title: Hash slots and hash tags
summary: "A Redis cluster splits its keys over 16384 hash slots, and each primary serves a range of them. Compute a key's slot with CLUSTER KEYSLOT and by hand with CRC16. See a node answer MOVED for a key it doesn't own, and why MSET of two keys on the same node still fails with CROSSSLOT. Then group keys into one slot with hash tags, so multi-key commands, transactions and scripts work on them."
minutes: 40
objectives:
  - Compute a key's hash slot with CLUSTER KEYSLOT, and the same number from CRC16 by hand
  - Explain why commands, transactions and scripts that touch several keys need every key in one slot, and how pipelines differ
  - Put related keys in one slot with a hash tag, and apply the rules for which part of a key is hashed
  - Look into one slot with CLUSTER COUNTKEYSINSLOT and CLUSTER GETKEYSINSLOT, and count keys across every node
sources:
  - title: "Redis cluster specification: key distribution model"
    url: https://redis.io/docs/latest/operate/oss_and_stack/reference/cluster-spec/
  - title: "Scale with Redis Cluster"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/scaling/
  - title: "Multi-key operations"
    url: https://redis.io/docs/latest/develop/using-commands/multi-key-operations/
  - title: "CLUSTER KEYSLOT"
    url: https://redis.io/docs/latest/commands/cluster-keyslot/
---

## 16384 slots

A cluster spreads its keys over several primaries, each called a shard, so the data and the load can be bigger than one server. It doesn't map keys to servers directly. There are exactly 16384 hash slots: every key belongs to one slot, and every slot belongs to one primary. To move data from one server to another, you move slots, and the keys in them go along. The [[resharding]] module, later in this part, does that.

`rlab cluster 3` starts three servers in cluster mode on ports 7000 to 7002, and joins them into a cluster with no replicas. `CLUSTER NODES` describes every node in one line. Its second, third and ninth fields are the address, the flags and the slots:

```console runnable
$ rlab stop

$ rlab cluster 3
cluster 7000-7002: 3 primaries, replicas for each: 0

$ redis-cli -p 7000 CLUSTER NODES | awk '{print $2, $3, $9}' | sort
127.0.0.1:7000@17000 myself,master 0-5460
127.0.0.1:7001@17001 master 5461-10922
127.0.0.1:7002@17002 master 10923-16383
```

The three primaries split the slots into three ranges: 0 to 5460, 5461 to 10922, and 10923 to 16383. The number after `@` is each node's cluster bus port, which the nodes use to talk to each other. `myself` marks the node that answered. The next module, [[creating-a-cluster]], reads the rest of the line.

## A key's slot

`CLUSTER KEYSLOT` gives the slot of a key. Cluster commands only work on a server started with `cluster-enabled yes`, which the lab server on 6379 isn't:

```console runnable
$ redis-cli CLUSTER KEYSLOT user:1
(error) ERR This instance has cluster support disabled

$ redis-cli -p 7000 CLUSTER KEYSLOT user:1
(integer) 10778

$ redis-cli -p 7000 CLUSTER KEYSLOT user:2
(integer) 6777

$ python3 -c 'import binascii, sys; print(binascii.crc_hqx(sys.argv[1].encode(), 0) % 16384)' user:1
10778
```

There's nothing to look up. The slot is `CRC16(key) mod 16384`, using the CRC16 variant called XMODEM, which Python's `binascii.crc_hqx` computes when it starts from 0. 16384 is 2 to the power 14, so the remainder is just the low 14 bits, and the cluster specification writes it as `CRC16(key) & 16383`. Every cluster client computes slots this way, on its own, to send each command straight to the right node.

`user:1` is in slot 10778, which 7001 serves. `user:2` is in slot 6777, which 7001 serves too.

## A node serves only its own slots

Send a write for `user:1` to each primary:

```console runnable
$ redis-cli -p 7000 SET user:1 alice
(error) MOVED 10778 127.0.0.1:7001

$ redis-cli -p 7001 SET user:1 alice
OK

$ redis-cli -p 7002 SET user:1 alice
(error) MOVED 10778 127.0.0.1:7001

$ redis-cli -c -p 7000 GET user:1
"alice"
```

Only 7001 takes the write. The others don't forward it. They answer with a `MOVED` error that names the key's slot and the node that serves it, and the client has to go there. `redis-cli -c` turns on cluster mode in the client, which follows those redirects by itself. The [[redirects-and-clients]] module, later in this part, covers `MOVED` and its partner `ASK` in depth.

## Commands with several keys need one slot

`user:2` is in slot 6777, on the same node as `user:1`. Try commands that touch both:

```console runnable
$ redis-cli -p 7001 SET user:2 bob
OK

$ redis-cli -p 7001 MSET user:1 a user:2 b
(error) CROSSSLOT Keys in request don't hash to the same slot

$ redis-cli -p 7001 MGET user:1 user:2
(error) CROSSSLOT Keys in request don't hash to the same slot

$ redis-cli -p 7001 DEL user:1 user:2
(error) CROSSSLOT Keys in request don't hash to the same slot

$ redis-cli -p 7001 RENAME user:1 user:9
(error) CROSSSLOT Keys in request don't hash to the same slot
```

Each one fails with `CROSSSLOT`, even though 7001 holds both keys. The rule is about slots, not nodes. A slot can move to another node at any moment, during a reshard. A command that spans two slots could then find itself spanning two nodes halfway through, and no single node could run it atomically. So a cluster refuses every multi-key command whose keys hash to different slots, wherever those slots happen to live. `RENAME user:1 user:9` fails because `user:9` is in a different slot from `user:1`.

The multi-key operations page in the docs, at `/develop/using-commands/multi-key-operations/`, lists the commands this applies to. In Redis Open Source with clustering on, they include `MGET`, `MSET`, `DEL`, `EXISTS`, `UNLINK` and `TOUCH`. They also include `RENAME`, `COPY`, `LMOVE`, `SMOVE`, every `...STORE` command such as `SUNIONSTORE`, the blocking pops given several keys, and `WATCH`.

## Hash tags

To use those commands, related keys have to share a slot. A hash tag makes them. If a key contains a `{`, and a `}` somewhere after it, with at least one character between the first `{` and the first `}` after it, only those characters are hashed. Otherwise the whole key is. Try the rule on some keys:

```console runnable
$ for k in user:1 '{user:1}:cart' '{user:1}:orders' bar 'foo{bar}{zap}' '{bar' 'foo{{bar}}zap' '{}' 'foo{}{bar}' 'foo{bar'; do echo "$(redis-cli -p 7000 CLUSTER KEYSLOT "$k") $k"; done
10778 user:1
10778 {user:1}:cart
10778 {user:1}:orders
5061 bar
5061 foo{bar}{zap}
4015 {bar
4015 foo{{bar}}zap
15257 {}
8363 foo{}{bar}
15278 foo{bar
```

- `{user:1}:cart` and `{user:1}:orders` hash only `user:1`, so they land in the same slot as `user:1` itself, 10778.
- `foo{bar}{zap}` hashes `bar`, from the first pair of braces only. It shares a slot with the plain key `bar`.
- `foo{{bar}}zap` hashes `{bar`, everything between the first `{` and the first `}` after it, so it shares a slot with the key `{bar`.
- `{}` and `foo{}{bar}` have nothing between the first `{` and the next `}`, so the whole key is hashed.
- `foo{bar` has no `}` after the `{`, so the whole key is hashed too.

With tags, the commands work:

```console runnable
$ redis-cli -c -p 7000 MSET '{user:1}:cart' book '{user:1}:orders' 3
OK

$ redis-cli -c -p 7000 MGET user:1 '{user:1}:cart' '{user:1}:orders'
1) "alice"
2) "book"
3) "3"
```

`user:1` has no tag, but its whole name is `user:1`, the same text the tagged keys hash. So it shares their slot, and one `MGET` reads all three.

A tag also puts all those keys on one node, along with every request for them. Tag by the unit that commands need together: one user, one order or one cart. A tag such as `{users}` on every user's keys would put them all in one slot, served by one primary, and the cluster would stop spreading that load.

## Transactions, scripts and pipelines

A transaction is checked the same way, when `EXEC` runs:

```console runnable
$ printf 'MULTI\nSET user:1 x\nSET user:2 y\nEXEC\n' | redis-cli -p 7001
OK
QUEUED
QUEUED
(error) CROSSSLOT Keys in request don't hash to the same slot

$ printf 'MULTI\nSET {user:1}:a x\nSET {user:1}:b y\nEXEC\n' | redis-cli -p 7001
OK
QUEUED
QUEUED
1) OK
2) OK
```

Both commands of the first transaction were queued, since 7001 serves both keys, but `EXEC` refused to run them together, so neither ran. With a tag, the transaction ran.

A transaction lives on one connection, to one node, so it has to go to the node that serves its slot. `redis-cli -c` doesn't help here. Send the same kind of transaction to 7000:

```console runnable
$ printf 'MULTI\nSET {user:2}:c x\nSET {user:2}:d y\nEXEC\n' | redis-cli -c -p 7000
OK
-> Redirected to slot [6777] located at 127.0.0.1:7001
OK
OK
(error) ERR EXEC without MULTI
```

7000 opened the transaction. The first `SET` got `MOVED`, and `redis-cli` followed it to 7001 on a new connection, where no transaction was open. Both `SET`s ran there on their own, one at a time, and `EXEC` failed. Cluster client libraries avoid this by sending `MULTI` to the node that serves the transaction's first key.

A command for a key on another node is refused as it's queued:

```console runnable
$ redis-cli -p 7001 CLUSTER KEYSLOT user:9
(integer) 11026

$ printf 'MULTI\nSET user:1 x\nGET user:9\nEXEC\n' | redis-cli -p 7001
OK
QUEUED
(error) MOVED 11026 127.0.0.1:7002
(error) EXECABORT Transaction discarded because of previous errors.
```

`user:9` is in slot 11026, on 7002. Its `GET` got `MOVED` instead of `QUEUED`, and `EXEC` then discarded the whole transaction, so `user:1` wasn't set either.

A script declares its keys in `KEYS`, and they're checked like a command's keys, before the script runs:

```console runnable
$ redis-cli -p 7001 EVAL "return redis.call('GET', KEYS[1])" 2 user:1 user:2
(error) CROSSSLOT Keys in request don't hash to the same slot
```

A key the script touches without declaring it is checked while the script runs, and how strictly depends on its first line. The [[lua-scripting]] module showed the `#!lua` line that declares a script's flags. A script without one runs in a mode kept for scripts older than Redis 7.0:

```console runnable
$ redis-cli -p 7001 EVAL "return redis.call('GET', 'user:2')" 1 user:1
"bob"

$ redis-cli -p 7001 EVAL "$(printf '#!lua\nreturn redis.call(\"GET\", \"user:2\")')" 1 user:1
(error) ERR Script attempted to access keys that do not hash to the same slot script: 51f4a0290b2618d4abbd4e1af4c4f4a756e56666, on @user_script:2.

$ redis-cli -p 7001 EVAL "$(printf '#!lua flags=allow-cross-slot-keys\nreturn redis.call(\"GET\", \"user:2\")')" 1 user:1
"bob"

$ redis-cli -p 7000 EVAL "$(printf '#!lua flags=allow-cross-slot-keys\nreturn redis.call(\"GET\", \"user:2\")')" 0
(error) ERR Script attempted to access a non local key in a cluster node script: a286bbc24ad0a3a9a2aa6a18d01d799446089c63, on @user_script:2.
```

- Without a `#!lua` line, the script read `user:2`, in another slot from its declared key, because 7001 happens to hold both.
- With `#!lua`, every key the script touches must be in the slot of its declared keys, so the same read failed.
- The flag `allow-cross-slot-keys` lifts that rule, and the read worked again.
- Nothing lifts the last rule: a node only runs a script on keys it holds. On 7000, the read failed with `non local key`.

Don't rely on the first or third form. After a reshard, `user:2` may move to another node, and the script starts failing. Declare every key in `KEYS`, and tag them into one slot.

A pipeline is different. It's only a batch of separate commands on one connection, and the node checks each command on its own:

```console runnable
$ printf 'SET user:1 x\nSET user:2 y\nSET a z\n' | redis-cli -p 7001
OK
OK
(error) MOVED 15495 127.0.0.1:7002
```

The first two run, in two slots, because 7001 serves both. The third gets `MOVED`, because `a` is in slot 15495, on 7002. The multi-key operations page lists pipelines as single-slot in a cluster, but the node doesn't treat a pipeline as one unit: it checks each command on its own. A cluster client splits a pipeline by node, and sends each node the commands for its own slots.

## Inside one slot

`CLUSTER COUNTKEYSINSLOT` counts the keys in a slot, and `CLUSTER GETKEYSINSLOT` lists up to a given number of them. Each answers only for the node you ask:

```console runnable
$ s=$(redis-cli -p 7000 CLUSTER KEYSLOT user:1); echo "slot $s"
slot 10778

$ for p in 7000 7001 7002; do echo "$p: $(redis-cli -p $p CLUSTER COUNTKEYSINSLOT $s)"; done
7000: 0
7001: 5
7002: 0

$ redis-cli -p 7001 CLUSTER GETKEYSINSLOT $s 10
1) "{user:1}:orders"
2) "{user:1}:cart"
3) "user:1"
4) "{user:1}:a"
5) "{user:1}:b"
```

Only 7001 holds keys in slot 10778. The other nodes report 0 rather than an error. Those keys are the ones you wrote: `user:1` and four tagged ones. Resharding tools use these two commands to move a slot's keys one batch at a time.

Commands about the whole keyspace see only the node you send them to. `DBSIZE`, `KEYS`, `SCAN` and `FLUSHALL` all work per node. `redis-cli --cluster call` sends one command to every node:

```console runnable
$ for p in 7000 7001 7002; do echo "$p: $(redis-cli -p $p DBSIZE)"; done
7000: 0
7001: 8
7002: 0

$ redis-cli --cluster call 127.0.0.1:7000 DBSIZE
>>> Calling DBSIZE
127.0.0.1:7000: 0
127.0.0.1:7001: 8
127.0.0.1:7002: 0
```

## Module commands across slots

The commands from the modules don't all follow the rule above. The multi-key operations page lists two different behaviours. Put three JSON documents and three time series in different slots:

```console runnable
$ for k in j:1 j:2 j:3; do redis-cli -c -p 7000 JSON.SET $k '$' "{\"n\":${k#j:}}" > /dev/null; echo "$(redis-cli -p 7000 CLUSTER KEYSLOT $k) $k"; done
4230 j:1
8421 j:2
12484 j:3

$ redis-cli -p 7000 JSON.MGET j:1 j:2 j:3 '$.n'
1) "[1]"
2) (nil)
3) (nil)

$ redis-cli -p 7001 JSON.MGET j:1 j:2 j:3 '$.n'
(error) MOVED 4230 127.0.0.1:7000

$ redis-cli -p 7001 COMMAND GETKEYS JSON.MGET j:1 j:2 j:3 '$.n'
1) "j:1"

$ for k in t:1 t:2 t:3; do redis-cli -c -p 7000 TS.ADD $k 1000 ${k#t:} LABELS kind cpu > /dev/null; echo "$(redis-cli -p 7000 CLUSTER KEYSLOT $k) $k"; done
2276 t:1
14471 t:2
10406 t:3

$ redis-cli -p 7000 TS.MGET FILTER kind=cpu
1) 1) "t:1"
   2) (empty array)
   3) 1) (integer) 1000
      2) 1
2) 1) "t:3"
   2) (empty array)
   3) 1) (integer) 1000
      2) 3
3) 1) "t:2"
   2) (empty array)
   3) 1) (integer) 1000
      2) 2
```

`JSON.MGET` gives no `CROSSSLOT` error. `COMMAND GETKEYS` shows why: it declares only its first key, so the cluster checks and routes it by `j:1` alone, and 7001 redirected it to 7000, which holds `j:1`. On 7000, it answered for the keys that node holds, and returned nil for the keys held elsewhere, as if they didn't exist. The docs call these partial results. Check the slots before you trust its answer.

`TS.MGET` works the other way. It selects series by their labels rather than by key, and it asks every shard, so it found all three. A command that fans out like that can't run inside a `MULTI` transaction or a script. The [[cluster-failures-and-limits]] module, [[cluster-failures-and-limits]], covers the query engine, which also searches every shard.

```console runnable
$ rlab stop
```

```quiz
id: hs-slot-formula
question: "How does a cluster pick the hash slot of the key user:1?"
options:
  - "It asks the node that last wrote the key"
  - text: "CRC16 of the key, modulo 16384"
    correct: true
  - "A random slot, recorded in nodes.conf"
  - "The key's length modulo the number of primaries"
explain: "The slot is pure arithmetic, so every client computes it the same way, and sends the command straight to the node that serves it."
```

```quiz
id: hs-same-node
question: "user:1 is in slot 10778 and user:2 in slot 6777, and the same primary serves both. What does MSET user:1 a user:2 b answer?"
options:
  - "OK, since one node holds both keys"
  - text: "CROSSSLOT, because the keys are in different slots"
    correct: true
  - "MOVED, to the node with the lower slot"
  - "OK, but only user:1 is written"
explain: "The rule is about slots, not nodes. A slot can move to another node at any time, so a command may never span two slots."
```

```quiz
id: hs-tag-rule
question: "Which part of foo{bar}{zap} does the cluster hash?"
options:
  - "foo{bar}{zap}, the whole key"
  - text: "bar"
    correct: true
  - "zap"
  - "bar}{zap"
explain: "Only what sits between the first { and the first } after it, as long as it isn't empty."
```

```quiz
id: hs-empty-tag
question: "Which part of foo{}{bar} does the cluster hash?"
options:
  - "bar"
  - "An empty string, so every such key lands in slot 0"
  - text: "The whole key, because the first pair of braces is empty"
    correct: true
  - "foo"
explain: "An empty tag doesn't count, and the cluster doesn't look for a later one."
```

```quiz
id: hs-hot-tag
question: "Every user's keys are tagged {users}, so any multi-key command works. What's the cost?"
options:
  - "None: tags only affect hashing"
  - text: "All those keys share one slot, so one primary holds and serves them all"
    correct: true
  - "Each key is stored twice"
  - "Commands on tagged keys are slower"
explain: "Tag by the unit commands need together, such as one user or one order, so the cluster can still spread the keys."
```

```quiz
id: hs-script-undeclared
question: "A script with no #!lua line declares only user:1 in KEYS, and also reads user:2, which is in another slot on the same node. What happens, and why is it risky?"
options:
  - "It's refused with CROSSSLOT"
  - text: "It runs, but after a reshard moves user:2 to another node, the same script fails"
    correct: true
  - "It runs, and the cluster moves user:2 next to user:1"
  - "It reads user:2 from whichever node holds it"
explain: "A script without a #!lua line may touch any key its node holds. Declare every key, and tag them into one slot."
```

```quiz
id: hs-shebang
question: "The same script now starts with #!lua and no flags. What does it answer?"
options:
  - "The value of user:2"
  - text: "An error: the script touched a key outside the slot of its declared keys"
    correct: true
  - "MOVED to the node for user:2"
  - "CROSSSLOT, before the script runs"
explain: "With #!lua, every key a script touches must share the slot of its declared keys, unless it sets the allow-cross-slot-keys flag."
```

```quiz
id: hs-pipeline
question: "A pipeline sent to one node holds SETs for keys in three slots. Two slots are on that node, and one is on another. What happens?"
options:
  - "The whole pipeline fails with CROSSSLOT"
  - text: "The two commands for local slots run, and the third gets MOVED"
    correct: true
  - "The node forwards the third command"
  - "Nothing runs until the client resends it as one MULTI"
explain: "A pipeline is a batch of separate commands. Each is checked on its own, and cluster clients split pipelines by node."
```

```quiz
id: hs-countkeys
question: "You ask a node that doesn't serve slot 10778 for CLUSTER COUNTKEYSINSLOT 10778. What does it answer?"
options:
  - "MOVED to the node that serves it"
  - text: "0: it holds no keys in that slot"
    correct: true
  - "The count across the whole cluster"
  - "An error"
explain: "Both COUNTKEYSINSLOT and GETKEYSINSLOT answer only for the node you ask."
```

```task
id: hs-tag
title: Keys that one command can write
goal: |
  A three-primary cluster runs on 7000 to 7002. Store user 42's cart and order count with a single `MSET`: the string `lamp` in a key named `{user:42}:cart`, and `2` in a key named `{user:42}:orders`.
setup: |
  rlab stop > /dev/null 2>&1
  rlab cluster 3 > /dev/null
hints:
  - "Both keys hash only `user:42`, so they share a slot, and `MSET` accepts them."
  - "`redis-cli -c` follows the redirect to the node that serves that slot."
checks:
  - name: both keys hold their values
    run: "redis-cli -c -p 7000 MGET '{user:42}:cart' '{user:42}:orders'"
    expect: |
      lamp
      2
solution: |
  redis-cli -c -p 7000 MSET '{user:42}:cart' lamp '{user:42}:orders' 2
```

```task
id: hs-owner
title: Which node holds a slot
goal: |
  A three-primary cluster runs on 7000 to 7002. Write the hash slot of the key `order:1002`, a space, and the port of the primary that serves that slot, into `~/owner.txt`, as one line such as `1234 7000`.
setup: |
  rlab stop > /dev/null 2>&1
  rlab cluster 3 > /dev/null
  rm -f ~/owner.txt
hints:
  - "`CLUSTER KEYSLOT order:1002` gives the slot. `CLUSTER NODES` gives each primary's range, in its ninth field."
  - "Or send a command for the key to any node without `-c`: a `MOVED` error names the node."
checks:
  - name: the slot and its primary
    run: "o=$(redis-cli -p 7000 GET order:1002 2>&1 | sed -n 's/^MOVED [0-9]* 127.0.0.1:\\([0-9]*\\)$/\\1/p'); [ -n \"$o\" ] || o=7000; [ \"$(cat ~/owner.txt)\" = \"$(redis-cli -p 7000 CLUSTER KEYSLOT order:1002) $o\" ] && echo right"
    expect: right
solution: |
  s=$(redis-cli -p 7000 CLUSTER KEYSLOT order:1002)
  p=$(redis-cli -p 7000 CLUSTER NODES | awk -v s=$s '{ split($9, r, "-"); if ($9 != "" && s >= r[1] && s <= r[2]) print substr($2, 11, 4) }')
  echo "$s $p" > ~/owner.txt
```
