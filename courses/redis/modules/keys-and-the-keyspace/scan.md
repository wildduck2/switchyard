---
id: scan
title: SCAN and KEYS
summary: "Iterate the keyspace with SCAN's cursor, MATCH, COUNT and TYPE, and know exactly what it promises: every key present for the whole scan is returned at least once, some may come twice, and none of it blocks the server. Then see why KEYS is fine on a laptop and dangerous in production."
minutes: 35
objectives:
  - Iterate with `SCAN cursor` until the cursor returns to 0
  - Filter with `MATCH` and `TYPE`, and say why `COUNT` is a hint
  - State SCAN's guarantees, including duplicates and keys added during the scan
  - Explain why `KEYS` blocks, and where it is still acceptable
  - Scan inside a collection with `HSCAN`, `SSCAN` and `ZSCAN`
sources:
  - title: "SCAN"
    url: https://redis.io/docs/latest/commands/scan/
  - title: "KEYS"
    url: https://redis.io/docs/latest/commands/keys/
---

## A cursor

`SCAN` takes a cursor and returns two things: the next cursor, and a batch of keys. Start at 0, pass each returned cursor back, and stop when the server returns 0:

```console runnable
$ redis-cli SCAN 0
1) "3200"
2)  1) "doc:75"
    2) "catalog:374"
    3) "doc:206"
    4) "doc:1282"
    5) "doc:519"
    6) "doc:1508"
    7) "product:423"
    8) "doc:1614"
    9) "doc:582"
   10) "doc:513"
   11) "doc:924"

$ redis-cli SCAN 0 COUNT 3
1) "512"
2) 1) "doc:75"
   2) "catalog:374"
   3) "doc:206"
   4) "doc:1282"
```

The first element of the reply is the next cursor, a number that only means something to the server. The second is the keys. With the default `COUNT` of 10, a batch holds about 10 keys. There is no state on the server between calls: the cursor itself encodes where in the hash table the scan is, which is why any number of scans can run at once and an abandoned one costs nothing.

A full scan in the shell:

```console runnable
$ c=0; n=0; while :; do r=$(redis-cli --raw SCAN $c COUNT 500); c=$(echo "$r" | head -1); n=$((n + $(echo "$r" | tail -n +2 | grep -c .))); [ "$c" = 0 ] && break; done; echo "$n keys"
3207 keys
```

That is what `redis-cli --scan` does for you.

## MATCH, COUNT and TYPE

```console runnable
$ redis-cli SCAN 0 MATCH 'ts:*' COUNT 1000
1) "522"
2) (empty array)

$ redis-cli SCAN 0 TYPE stream COUNT 5000
1) "0"
2) 1) "stream:orders"
```

- **`MATCH pattern`** filters with a glob, but only after the keys are read. A scan with a narrow pattern can return empty batches with a non-zero cursor: the server looked at its batch of slots and none matched. Keep going until the cursor is 0.
- **`COUNT n`** is a hint for how much work to do per call, not a number of results. Larger means fewer round trips and longer calls. On small encodings (a small set or hash scanned with `SSCAN` or `HSCAN`), the whole thing comes back at once whatever the count.
- **`TYPE type`** (6.0) returns only keys of that type, filtered on the server, which saves a `TYPE` call per key.

## What SCAN guarantees

The docs state the guarantees precisely:

- A key that is **present for the whole scan** is returned **at least once**.
- A key that is **added or removed during** the scan may or may not be returned.
- A key **may be returned more than once**, especially when the table grows or shrinks during the scan. De-duplicate if it matters.
- The scan **always ends**, as long as the keyspace does not grow without bound while it runs.

```console runnable
$ redis-cli --scan --count 7 | sort | uniq -d | wc -l
0
```

Here no key came back twice, because nothing changed during the scan; on a server taking writes, some can.

## KEYS

`KEYS pattern` returns every matching key in one reply:

```console runnable
$ redis-cli KEYS 'ts:*'
1) "ts:sensor:3"
2) "ts:sensor:4"
3) "ts:sensor:1"
4) "ts:sensor:2"
```

It walks the whole keyspace in one command, O(N) in the number of keys, while nothing else runs. On this server's 3,207 keys it takes a fraction of a millisecond. On a production server with 50 million, it blocks every client for seconds. The docs say it plainly: consider it a command for debugging, and in production use `SCAN` or keep a set of the keys you will need to list. Many teams rename or disable it with an ACL.

## Scanning inside a collection

The same cursor design works inside large keys: `HSCAN` for hash fields, `SSCAN` for set members and `ZSCAN` for sorted-set members with scores. Each has `MATCH` and `COUNT`, and `HSCAN` has `NOVALUES` to return fields only:

```console runnable
$ redis-cli ZSCAN leaderboard:global 0 MATCH 'player:99?' COUNT 1000
1) "1023"
2)  1) "player:999"
    2) "37047"
    3) "player:993"
    4) "86300"
    5) "player:991"
    6) "56259"
    7) "player:992"
    8) "24443"
    9) "player:994"
   10) "48363"
   11) "player:996"
   12) "96813"
   13) "player:998"
   14) "66164"
   15) "player:990"
   16) "40928"
   17) "player:995"
   18) "58571"
   19) "player:997"
   20) "15960"

$ redis-cli HSCAN user:1 0 NOVALUES
1) "0"
2) 1) "name"
   2) "email"
   3) "country"
   4) "plan"
   5) "signup"
   6) "visits"
```

Each type's module comes back to its scan.

```mistakes
- **Stopping when a batch is empty.** An empty batch with a non-zero cursor means "nothing matched here, keep going". Stop only at cursor 0.
- **Treating `COUNT` as a limit.** It is a hint for the work per call; a batch can hold more or fewer keys.
- **Assuming each key comes back once.** SCAN may return duplicates. De-duplicate when the caller cares.
- **Using `KEYS` in application code.** It blocks the server for the length of the keyspace.
```

## Practice

```quiz
id: scan-empty-batch
question: SCAN 0 MATCH 'job:*' returns cursor 1792 and no keys. What does that mean?
options:
  - There are no job keys
  - text: Nothing matched in that batch; keep scanning from 1792 until the cursor is 0
    correct: true
  - The scan failed
  - COUNT was too small to return any key
explain: MATCH filters after reading. Only cursor 0 means the scan is finished.
```

```quiz
id: scan-guarantee
question: A key exists for the whole duration of a full SCAN. What is guaranteed?
options:
  - It is returned exactly once
  - text: It is returned at least once, and maybe more than once
    correct: true
  - It is returned unless the server is busy
  - Nothing
explain: SCAN guarantees full coverage for keys present throughout, but not uniqueness.
```

```task
id: scan-loop-task
title: Count with a cursor
goal: |
  Write a shell loop that uses `SCAN` with `TYPE hash` until the cursor returns to 0, counts the keys it returns, and writes the count to `~/lab/hashes.txt` as a bare number.
setup: mkdir -p /home/learner/lab
hints:
  - '`redis-cli --raw SCAN $c TYPE hash COUNT 1000` prints the cursor on the first line and the keys after it.'
  - 'Loop until the cursor is 0; count the key lines with `grep -c .`.'
checks:
  - name: hashes.txt has the number of hash keys
    run: |
      c=0; n=0; while :; do r=$(redis-cli --raw SCAN $c TYPE hash COUNT 1000); c=$(echo "$r" | head -1); n=$((n + $(echo "$r" | tail -n +2 | grep -c .))); [ "$c" = 0 ] && break; done
      [ "$(cat /home/learner/lab/hashes.txt)" = "$n" ] && echo "counted all $n" | sed 's/ [0-9]*$//' || echo "hashes.txt says $(cat /home/learner/lab/hashes.txt), the server has $n"
    expect: counted all
solution: |
  c=0; n=0; while :; do r=$(redis-cli --raw SCAN $c TYPE hash COUNT 1000); c=$(echo "$r" | head -1); n=$((n + $(echo "$r" | tail -n +2 | grep -c .))); [ "$c" = 0 ] && break; done; echo $n > ~/lab/hashes.txt
  cat ~/lab/hashes.txt
```
