---
id: big-keys
title: Finding and fixing big keys
summary: "A single huge key slows every command that touches it, spikes network and replication traffic, and unbalances a cluster. Find big keys with redis-cli's --bigkeys, --memkeys and --keystats scans, confirm with MEMORY USAGE, and fix them: split a giant hash into buckets, read it in pages with HSCAN, and delete it without blocking."
minutes: 35
objectives:
  - Say what makes a key big, and the five ways a big key hurts
  - Find big keys with `--bigkeys`, `--memkeys` and `--keystats`, and confirm with `MEMORY USAGE`
  - Read a big collection in pages with `HSCAN` instead of `HGETALL`
  - Split a big hash into buckets addressed by a hash of the field
  - Delete a big key without blocking, with `UNLINK` or in batches
sources:
  - title: "redis-cli"
    url: https://redis.io/docs/latest/develop/tools/cli/
  - title: "MEMORY USAGE"
    url: https://redis.io/docs/latest/commands/memory-usage/
---

## What makes a key big

There is no fixed line, but a few hundred KB for a string, or tens of thousands of elements in a collection, deserves a look, and megabytes or millions of elements are trouble:

- **Slow commands.** `HGETALL`, `SMEMBERS`, `LRANGE 0 -1` and `DEL` on it are O(N) and block the server ([[event-loop-and-threads]]).
- **Network spikes.** One read sends megabytes, filling the client's output buffer and the network.
- **Replication.** A write to it is sent to every replica, and a large value can overflow the replication buffer.
- **Cluster imbalance.** A key lives in one slot on one node, so one big key makes one node much fuller and busier than the rest.
- **Slow migration.** Moving its slot between nodes means moving the whole key at once.

## A server with a few big keys

A private server on port 6409 with 10,000 ordinary keys and three big ones:

```console runnable
$ redis-cli -p 6409 SHUTDOWN NOSAVE 2> /dev/null; mkdir -p ~/lab/big && redis-server --port 6409 --save '' --enable-debug-command local --dir ~/lab/big --logfile ~/lab/big/log --daemonize yes; until redis-cli -p 6409 PING > /dev/null 2>&1; do sleep 0.1; done

$ redis-cli -p 6409 DEBUG POPULATE 10000 small 50 > /dev/null; redis-cli -p 6409 EVAL "for i = 1, 300000 do redis.call('HSET', 'profiles', 'user:' .. i, 'some profile data for user ' .. i) end for i = 1, 200000 do redis.call('RPUSH', 'events', 'event ' .. i) end redis.call('SET', 'blob', string.rep('x', 2000000)) return 1" 0
(integer) 1
```

## Finding them

`redis-cli --bigkeys` scans the keyspace with `SCAN`, so it does not block the server, and reports the key with the most elements of each type:

```console runnable
$ redis-cli -p 6409 --bigkeys | sed -n '/summary/,$p'
-------- summary -------

Sampled 10003 keys in the keyspace!
Total key length in bytes is 98908 (avg len 9.89)

Biggest   list found "events" has 200000 items
Biggest   hash found "profiles" has 300000 fields
Biggest string found "blob" has 2000000 bytes

1 lists with 200000 items (00.01% of keys, avg size 200000.00)
1 hashs with 300000 fields (00.01% of keys, avg size 300000.00)
0 streams with 0 entries (00.00% of keys, avg size 0.00)
10001 strings with 2500000 bytes (99.98% of keys, avg size 249.98)
0 sets with 0 members (00.00% of keys, avg size 0.00)
0 zsets with 0 members (00.00% of keys, avg size 0.00)
```

Elements are not bytes, though: a list of 200,000 short items may be smaller than a hash of 50,000 long ones. `--memkeys` ranks by `MEMORY USAGE` instead, and `--keystats`, new in recent versions, combines both with a distribution of sizes:

```console runnable
$ redis-cli -p 6409 --keystats | sed -n '/Top 10 key sizes/,/^$/p'
--- Top 10 key sizes ---
  1   24.67M hash       "profiles"
  2    2.58M list       "events"
  3    2.00M string     "blob"
  4      85B string     "small:7673"
  5      85B string     "small:7479"
  6      85B string     "small:4861"
  7      85B string     "small:7786"
  8      85B string     "small:7756"
  9      85B string     "small:7221"
 10      85B string     "small:6966"

$ redis-cli -p 6409 MEMORY USAGE profiles
(integer) 25869329
```

The hash of profiles is the real problem, at about 25 MB in one key; the list and the string are around 2 to 2.5 MB each, big for one value but a tenth of the hash. These scans take a while on a big keyspace but stay polite, and `-i 0.1` makes them pause between batches on a busy production server.

## Reading a big key in pages

`HGETALL profiles` would send 300,000 fields in one reply. `HSCAN` returns them a page at a time, with a cursor, like `SCAN` does for keys ([[keys-and-the-keyspace]]):

```console runnable
$ redis-cli -p 6409 HSCAN profiles 0 COUNT 3 | head -7
65536
user:91948
some profile data for user 91948
user:164323
some profile data for user 164323
user:24372
some profile data for user 24372
```

The first line is the cursor for the next call; a cursor of 0 means done. `SSCAN` and `ZSCAN` do the same for sets and sorted sets, and lists are read in ranges with `LRANGE`.

## Splitting it

The lasting fix is to not have the big key. A hash of 300,000 profiles can become 1,000 hashes of about 300 each: the bucket is chosen by a hash of the field, so a reader finds a profile with one computation and one `HGET`, and every bucket stays a compact listpack ([[memory]]):

```console runnable
$ redis-cli -p 6409 EVAL "local cursor = '0' repeat local r = redis.call('HSCAN', KEYS[1], cursor, 'COUNT', 1000) cursor = r[1] local f = r[2] for i = 1, #f, 2 do local n = tonumber(string.match(f[i], '%d+')) redis.call('HSET', 'profiles:' .. (n % 1000), f[i], f[i + 1]) end until cursor == '0' return 1" 1 profiles
(integer) 1

$ redis-cli -p 6409 HGET profiles:4 user:12004
"some profile data for user 12004"

$ redis-cli -p 6409 OBJECT ENCODING profiles:4; redis-cli -p 6409 HLEN profiles:4
"listpack"
(integer) 300

$ total=0; for i in 0 1 2 3 4; do total=$((total + $(redis-cli -p 6409 MEMORY USAGE profiles:$i))); done; echo "5 buckets: $total bytes, so about $((total * 200 / 1000000)) MB for all 1000"
5 buckets: 71060 bytes, so about 14 MB for all 1000
```

The split happened inside one script for brevity; on a live server it would run in batches from a client, with the application reading from the new buckets first and the old hash as a fallback until the move finishes. The bucket here is the user number modulo 1,000; in general a hash function such as CRC32 of the field picks it. The buckets as listpacks take less memory than the one hash table, and in a cluster they spread across all the nodes.

## Deleting it

The old hash is still there. Delete it without blocking:

```console runnable
$ redis-cli -p 6409 UNLINK profiles
(integer) 1

$ redis-cli -p 6409 SHUTDOWN NOSAVE
```

`UNLINK` frees it on the background thread (the previous lesson). On a server where that is not enough, for instance because a replica would apply a plain `DEL` inline, a big collection can be emptied in batches first: `HSCAN` a page, `HDEL` its fields, repeat, then delete the empty key. Lists shrink with repeated `LTRIM`, and sorted sets with `ZREMRANGEBYRANK`.

```mistakes
- **Running KEYS to look for big keys.** It blocks; --bigkeys, --memkeys and --keystats use SCAN.
- **Judging size by element count alone.** Check bytes with --memkeys or MEMORY USAGE.
- **HGETALL on a hash of hundreds of thousands of fields.** Page through it with HSCAN.
- **Keeping one ever-growing collection per feature.** Bucket it before it becomes a problem.
```

## Practice

```quiz
id: bk-hurt
question: Which of these is not a problem a big key causes?
options:
  - Slow O(N) commands on it
  - Network and replication spikes
  - Cluster imbalance
  - text: Slower commands on other, small keys when nothing touches the big key
    correct: true
explain: Only operations on the big key itself cost more, though they block others while they run.
```

```quiz
id: bk-scan
question: Why is redis-cli --bigkeys safe to run on a production server?
options:
  - It runs on a replica
  - text: It walks the keyspace with SCAN in small batches
    correct: true
  - It reads the RDB file
  - It is read-only
explain: '-i adds pauses between batches.'
```

```quiz
id: bk-mem
question: '--bigkeys reports a list with 200,000 items as the biggest list. Is it the key using the most memory?'
options:
  - Yes, always
  - text: Not necessarily; --bigkeys counts elements, so check bytes with --memkeys or MEMORY USAGE
    correct: true
  - Only for lists
  - It reports bytes
explain: The 300,000-field hash used ten times more.
```

```quiz
id: bk-bucket
question: How does a reader find a profile after the hash is split into 1,000 buckets?
options:
  - It scans all buckets
  - text: It computes the bucket from the field, then runs one HGET on it
    correct: true
  - It asks a bucket index
  - It uses HGETALL
explain: Same cost as before the split.
```

```task
id: bk-find
title: Find the biggest key
goal: |
  The database 6 on the lab server holds 2,000 small keys and one key that uses far more memory than the rest, whatever its type. Find it, and save its name to `/home/learner/lab/biggest.txt`.
setup: |
  mkdir -p /home/learner/lab
  chown learner:learner /home/learner/lab
  rm -f /home/learner/lab/biggest.txt
  redis-cli -n 6 FLUSHDB >/dev/null
  redis-cli -n 6 EVAL "for i = 1, 2000 do redis.call('SET', 'item:' .. i, string.rep('v', 40)) end for i = 1, 30000 do redis.call('ZADD', 'scores:archive', i, 'player-with-a-long-name-' .. i) end return 1" 0 >/dev/null
hints:
  - "`redis-cli -n 6 --memkeys` ranks the biggest key of each type by memory."
  - "`redis-cli -n 6 --keystats | sed -n '/Top 10 key sizes/,/^$/p'` lists the largest keys."
checks:
  - name: the biggest key is named
    run: cat /home/learner/lab/biggest.txt
    expect: scores:archive
solution: |
  redis-cli -n 6 --keystats | sed -n '/Top 10 key sizes/{n;p}' | awk '{print $4}' | tr -d '"' > ~/lab/biggest.txt
  cat ~/lab/biggest.txt
```
