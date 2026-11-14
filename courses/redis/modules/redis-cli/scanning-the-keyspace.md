---
id: scanning-the-keyspace
title: Scanning the keyspace
summary: "List keys without blocking the server with --scan and its pattern and count, then find the keys that cost the most: --bigkeys by element count, --memkeys by memory, --keystats for both with percentiles, and --hotkeys by access frequency."
minutes: 35
objectives:
  - List keys safely with `--scan`, `--pattern` and `--count`, and say why not `KEYS *`
  - Find the largest key of each type with `--bigkeys`
  - Find the keys that use the most memory with `--memkeys` and `--memkeys-samples`
  - Read `--keystats`'s top keys and its size percentiles
  - Say what `--hotkeys` needs, and slow a scan down with `-i`
sources:
  - title: "Redis CLI"
    url: https://redis.io/docs/latest/develop/tools/cli/
---

## --scan

`redis-cli --scan` lists every key, using the `SCAN` command in a loop: each call returns a few keys and a cursor, and the next call continues from the cursor. The server answers each call quickly, so other clients keep being served while the list is built. The keyspace module explains SCAN's guarantees.

```console runnable
$ redis-cli --scan | wc -l
3207

$ redis-cli --scan --pattern 'ts:*'
"ts:sensor:2"
"ts:sensor:1"
"ts:sensor:4"
"ts:sensor:3"

$ redis-cli --scan --pattern 'user:1?' | sort
user:10
user:11
user:12
user:13
user:14
user:15
user:16
user:17
user:18
user:19
```

At a terminal, `--scan` prints each key in quotes; into a pipe, as with `sort` here, it prints them bare. The order is the order SCAN found them, which is not sorted. `--pattern` is a glob: `*` any characters, `?` one character, `[abc]` one of a set. The match is done on the server, after the keys are read, so a pattern does not make the scan cheaper: the server still walks the whole keyspace. `--count` asks for more keys per call, which means fewer round trips and slightly longer calls.

`KEYS *` would give the same list in one call, and on a server with millions of keys that one call blocks every other client until it ends. Use `--scan` on any server that matters.

## --bigkeys

`--bigkeys` scans the keyspace and, for each type, remembers the key with the most elements (or the longest string):

```console runnable
$ redis-cli --bigkeys | tail -32

# Scanning the entire keyspace to find biggest keys as well as
# average sizes per key type.  You can use -i 0.1 to sleep 0.1 sec
# per 100 SCAN commands (not usually needed).

[00.00%] Biggest hash   found so far "doc:1045" with 5 fields
[00.00%] Biggest hash   found so far "product:401" with 8 fields
[44.43%] Biggest stream found so far "stream:orders" with 1000 entries
[54.26%] Biggest zset   found so far "geo:cities" with 52 members
[80.36%] Biggest zset   found so far "leaderboard:global" with 1000 members

-------- summary -------

Sampled 3207 keys in the keyspace!
Total key length in bytes is 27254 (avg len 8.50)

Biggest   hash found "product:401" has 8 fields
Biggest stream found "stream:orders" has 1000 entries
Biggest   zset found "leaderboard:global" has 1000 members

0 lists with 0 items (00.00% of keys, avg size 0.00)
2700 hashs with 15200 fields (84.19% of keys, avg size 5.63)
1 streams with 1000 entries (00.03% of keys, avg size 1000.00)
0 strings with 0 bytes (00.00% of keys, avg size 0.00)
4 TSDB-TYPEs with 0 ? (00.12% of keys, avg size 0.00)
0 sets with 0 members (00.00% of keys, avg size 0.00)
500 ReJSON-RLs with 0 ? (15.59% of keys, avg size 0.00)
2 zsets with 1052 members (00.06% of keys, avg size 526.00)
```

While it scans it prints each new record holder, and the summary lists the biggest key found for each type, then how many keys of each type there are, their total elements and the average. `stream:orders` is the biggest stream with 1000 entries and `leaderboard:global` the biggest sorted set with 1000 members. The lab data has no plain strings or lists, and the module types, JSON and time series, show `0 ?` because `--bigkeys` has no element count for them. "Biggest" here means elements, not bytes: a hash with 20 long fields can use more memory than one with 100 short ones.

## --memkeys

`--memkeys` measures bytes, with `MEMORY USAGE` on each key it scans:

```console runnable
$ redis-cli --memkeys | tail -22
[54.26%] Biggest zset   found so far "geo:cities" with 1038 bytes
[80.36%] Biggest zset   found so far "leaderboard:global" with 78677 bytes

-------- summary -------

Sampled 3207 keys in the keyspace!
Total key length in bytes is 27254 (avg len 8.50)

Biggest   hash found "doc:1941" has 2411 bytes
Biggest stream found "stream:orders" has 49259 bytes
Biggest TSDB-TYPE found "ts:sensor:1" has 13882 bytes
Biggest ReJSON-RL found "catalog:254" has 632 bytes
Biggest   zset found "leaderboard:global" has 78677 bytes

0 lists with 0 bytes (00.00% of keys, avg size 0.00)
2700 hashs with 4985208 bytes (84.19% of keys, avg size 1846.37)
1 streams with 49259 bytes (00.03% of keys, avg size 49259.00)
0 strings with 0 bytes (00.00% of keys, avg size 0.00)
4 TSDB-TYPEs with 55512 bytes (00.12% of keys, avg size 13878.00)
0 sets with 0 bytes (00.00% of keys, avg size 0.00)
500 ReJSON-RLs with 284752 bytes (15.59% of keys, avg size 569.50)
2 zsets with 79715 bytes (00.06% of keys, avg size 39857.50)
```

Now the answer is in bytes, and the winner changed: the biggest hash by fields was a product with 8 of them, but the biggest by memory is an article, whose 1,536-byte vector makes it weigh more than its five fields suggest. The module types now get sizes too. `MEMORY USAGE` samples the elements of a large collection rather than measuring every one, and `--memkeys-samples n` sets how many; `0` measures all of them, which is exact and slower.

## --keystats

`--keystats`, new in 8.0, combines both and adds percentiles: the top keys by memory and by length, and the distribution of key sizes:

```console runnable
$ redis-cli --keystats --top 3 | tail -30

Key size Percentile Total keys
-------- ---------- -----------
    132B    0.0312%           1
   2.30K   52.6037%        1687
   2.34K   79.5447%        2551
   2.34K   89.7100%        2877
   2.35K   93.8884%        3011
   2.35K   97.5055%        3127
   2.35K   98.9710%        3174
   2.35K   99.4387%        3189
   2.35K   99.7505%        3199
   2.35K   99.8129%        3201
  13.56K   99.9376%        3205
  48.10K   99.9688%        3206
  76.83K  100.0000%        3207
Note: 0.01% size precision, Mean: 1.66K, StdDeviation: 1.87K

Key name length Percentile Total keys
--------------- ---------- -----------
            18B  100.0000%        3207
Total key length is 26.62K (8B avg)

Type        Total keys  Keys % Tot size Avg size  Total length/card Avg ln/card
--------- ------------ ------- -------- -------- ------------------ -----------
hash              2700  84.19%    4.75M    1.80K       15200 fields        5.63
stream               1   0.03%   48.10K   48.10K       1000 entries     1000.00
TSDB-TYPE            4   0.12%   54.21K   13.55K                 -           - 
ReJSON-RL          500  15.59%  278.08K     569B                 -           - 
zset                 2   0.06%   77.85K   38.92K       1052 members      526.00
```

The report starts with the top keys by memory and by length, which `tail` cut off here, and ends with the distribution shown: half the keys are under 2.30K, and only the last three, the time series, the stream and the leaderboard, are larger than 2.35K. The table at the bottom sums it all by type. The percentiles answer the question the top lists cannot: what a typical key costs. A server where the 99th percentile is ten times the median has a few heavy keys worth looking at. `--cursor n` resumes a scan from a cursor after an interruption, which on a large server saves starting over.

## --hotkeys

`--hotkeys` looks for the keys accessed most often. It reads each key's **access frequency counter**, which the server keeps only under an LFU eviction policy:

```console runnable
$ redis-cli --hotkeys | tail -3
Error: ERR An LFU maxmemory policy is not selected, access frequency not tracked. Please note that when switching between policies at runtime LRU and LFU data will take some time to adjust.
# average sizes per key type.  You can use -i 0.1 to sleep 0.1 sec
# per 100 SCAN commands (not usually needed).
```

With the default `noeviction` policy it refuses and says why. The eviction module turns LFU on and comes back to it, and 8.6's `HOTKEYS` command tracks hot keys without that requirement.

## Being gentle with a busy server

Each of these modes sends many commands. `-i seconds` makes redis-cli sleep between batches: with `--scan` after every `SCAN` call, and with `--bigkeys`, `--memkeys`, `--keystats` and `--hotkeys` after every 100. `-i 0.01` on a busy production server costs little time and keeps the extra load low.

```mistakes
- **Running `KEYS *` on a production server.** It blocks every client while it walks the keyspace. Use `--scan` or `SCAN`.
- **Expecting `--pattern` to make a scan cheap.** The server still reads every key; the pattern only filters what it returns.
- **Reading `--bigkeys` as memory.** It counts elements. Use `--memkeys` or `--keystats` for bytes.
- **Running `--hotkeys` on a server without an LFU policy.** It has no frequency counters to read and says so.
```

## Practice

```quiz
id: scan-vs-keys
question: Why is redis-cli --scan safe on a busy server when KEYS * is not?
options:
  - '--scan reads a replica'
  - text: It uses SCAN, many short calls with a cursor, so other clients are served between them
    correct: true
  - '--scan only returns a sample'
  - KEYS * is deprecated
explain: KEYS walks the whole keyspace in one call, during which nothing else runs.
```

```quiz
id: bigkeys-vs-memkeys
question: Which mode ranks keys by bytes of memory?
options:
  - '--bigkeys'
  - text: '--memkeys'
    correct: true
  - '--hotkeys'
  - '--scan'
explain: '--bigkeys ranks by element count or string length; --memkeys calls MEMORY USAGE on each key.'
```

```task
id: scan-count-sensors
title: Count the matching keys
goal: |
  Write the number of keys whose names start with `doc:1` (such as `doc:1`, `doc:17` and `doc:1999`) to `~/lab/doc1.txt`, as a bare number. Use a scan, not KEYS.
setup: mkdir -p /home/learner/lab
hints:
  - '`redis-cli --scan --pattern "doc:1*"` lists them.'
  - '`wc -l` counts lines.'
checks:
  - name: doc1.txt has the count
    run: tr -d ' ' < /home/learner/lab/doc1.txt
    expect: "1111"
solution: |
  redis-cli --scan --pattern 'doc:1*' | wc -l > ~/lab/doc1.txt
  cat ~/lab/doc1.txt
```

```task
id: scan-biggest-stream
title: The biggest of its type
goal: |
  Write the name of the biggest sorted set in the server, as `redis-cli --bigkeys` reports it, to `~/lab/bigzset.txt`, the key name alone.
setup: mkdir -p /home/learner/lab
hints:
  - 'The summary has a line `Biggest   zset found ...` with the key name in quotes.'
  - '`grep` the line, then `cut -d"\"" -f2` keeps what is between the first two quotes.'
checks:
  - name: bigzset.txt names the biggest sorted set
    run: cat /home/learner/lab/bigzset.txt
    expect: leaderboard:global
solution: |
  redis-cli --bigkeys | grep '^Biggest *zset found' | cut -d'"' -f2 > ~/lab/bigzset.txt
  cat ~/lab/bigzset.txt
```
