---
id: the-rdb-file
title: Inside the RDB file
summary: "Look inside dump.rdb: the REDIS header and format version, the auxiliary fields, the per-key records, compression and the closing checksum. Check a file with redis-check-rdb, break one on purpose and watch both the checker and the server refuse it, and meet the settings that control where and how snapshots are written, plus DEBUG RELOAD."
minutes: 30
objectives:
  - Read the RDB header and version, and list the file's sections
  - Check a file with `redis-check-rdb`, and read its report
  - Corrupt a copy and see the checksum catch it, in the checker and at startup
  - Set `dir`, `dbfilename`, `rdbcompression`, `rdbchecksum` and `stop-writes-on-bgsave-error`
  - Explain why copying `dump.rdb` while the server runs is safe
sources:
  - title: "Redis persistence"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/persistence/
---

## A snapshot to look at

A private server on port 6410 with a few keys of different types, saved:

```console runnable
$ redis-cli -p 6410 SHUTDOWN NOSAVE 2> /dev/null; rm -rf ~/lab/rdb && mkdir -p ~/lab/rdb && redis-server --port 6410 --save '' --dir ~/lab/rdb --logfile ~/lab/rdb/log --enable-debug-command local --daemonize yes; until [ "$(redis-cli -p 6410 PING 2> /dev/null)" = PONG ]; do sleep 0.1; done

$ redis-cli -p 6410 SET greeting hello > /dev/null; redis-cli -p 6410 HSET user:1 name Ana > /dev/null; redis-cli -p 6410 RPUSH queue a b c > /dev/null; redis-cli -p 6410 SET session:x token EX 3600 > /dev/null; redis-cli -p 6410 SAVE
OK
```

`SAVE` is fine here: the server has no other clients.

## The format

```console runnable
$ head -c 9 ~/lab/rdb/dump.rdb; echo
REDIS0015

$ od -A d -c ~/lab/rdb/dump.rdb | head -6
0000000   R   E   D   I   S   0   0   1   5 372  \t   r   e   d   i   s
0000016   -   v   e   r 006   8   .   1   0   .   3 372  \n   r   e   d
0000032   i   s   -   b   i   t   s 300   @ 372 005   c   t   i   m   e
0000048 302 301   ? 367   j 372  \b   u   s   e   d   -   m   e   m 302
0000064 330 205  \r  \0 372  \b   a   o   f   -   b   a   s   e 300  \0
0000080 376  \0 373 004 001 022 005   q   u   e   u   e 001 002 020 020
```

An RDB file is a stream of records, each introduced by a one-byte opcode:

- **The header**, the magic `REDIS` and a four-digit format version: `0015` for this server. A server loads files of its own version or older, never newer, which matters when downgrading.
- **Auxiliary fields** (opcode `0xFA`, `372` in octal): the Redis version that wrote the file, word size, creation time, memory in use, and whether the file is the base of an append-only file.
- **Database selector** (`0xFE`, `376`) and **resize hints** (`0xFB`): which database follows, and how many keys and expiring keys it holds, so loading can size the hash tables at once.
- **Key records**: an optional expiry (`0xFC`, `374`, a millisecond timestamp), a type byte, the key, and the value in its type's serialised form. Small collections are stored in their listpack encoding as one blob, so loading them is a copy, not a rebuild.
- **The end** (`0xFF`) and an 8-byte CRC64 checksum of everything before it.

Strings longer than 20 bytes are compressed with LZF when `rdbcompression` is on, the default.

## redis-check-rdb

`redis-check-rdb` reads a file the way the server would at startup, without loading it into a server:

```console runnable
$ redis-check-rdb ~/lab/rdb/dump.rdb
[offset 0] Checking RDB file /home/learner/lab/rdb/dump.rdb
[offset 27] AUX FIELD redis-ver = '8.10.3'
[offset 41] AUX FIELD redis-bits = '64'
[offset 53] AUX FIELD ctime = '1794588609'
[offset 68] AUX FIELD used-mem = '886232'
[offset 80] AUX FIELD aof-base = '0'
[offset 82] Selecting DB ID 0
[offset 189] Checksum OK
[offset 189] \o/ RDB looks OK! \o/
[info] 4 keys read
[info] 1 expires
[info] 0 already expired
[info] 0 subexpires
```

Four keys, one with an expiry, a valid checksum. Run it on a backup before trusting it, and on a file a server refuses to load to see where it breaks.

## A corrupted copy

Change the last byte of a copy of the file, which is part of the checksum:

```console runnable
$ cp ~/lab/rdb/dump.rdb ~/lab/rdb/broken.rdb; printf 'Z' | dd of=$HOME/lab/rdb/broken.rdb bs=1 seek=$(( $(stat -c %s ~/lab/rdb/broken.rdb) - 1 )) conv=notrunc 2> /dev/null

$ redis-check-rdb ~/lab/rdb/broken.rdb > ~/lab/rdb/check.txt; echo "exit status $?"; grep -A2 'ERROR DETECTED' ~/lab/rdb/check.txt
exit status 1
--- RDB ERROR DETECTED ---
[offset 189] RDB CRC error
[additional info] While doing: check-sum

$ mkdir -p ~/lab/rdb/broken && cp ~/lab/rdb/broken.rdb ~/lab/rdb/broken/dump.rdb; redis-server --port 6412 --save '' --dir ~/lab/rdb/broken --logfile ~/lab/rdb/broken/log --daemonize yes; sleep 1; redis-cli -p 6412 PING; grep -m1 'Wrong RDB checksum' ~/lab/rdb/broken/log
Could not connect to Redis at 127.0.0.1:6412: Connection refused
1111517:M 13 Nov 2026 16:50:09.058 # Wrong RDB checksum expected: (65f83796ef7235f1) but got (5af83796ef7235f1). Aborting now.
```

The checker found the checksum wrong and exited with status 1, so a backup script can test it. Damage inside the data is caught too, often earlier, as a broken structure such as an invalid listpack. A server started on the broken file refused to start at all rather than serve damaged data, and logged why. A corrupted backup is discovered when it is needed, unless someone checks it first. `rdbchecksum no` saves a few percent of save and load time by skipping the checksum, at the cost of this protection.

## Settings and safe copies

| Setting | Default | Meaning |
|---|---|---|
| `dir` | the working directory | where `dump.rdb`, the AOF directory and temporary files go |
| `dbfilename` | `dump.rdb` | the snapshot's file name |
| `rdbcompression` | yes | LZF-compress long strings |
| `rdbchecksum` | yes | write and verify the CRC64 |
| `stop-writes-on-bgsave-error` | yes | refuse writes while the last background save failed, so a broken disk is noticed |
| `rdb-del-sync-files` | no | delete RDB files made only for replication when persistence is off |

The child writes a temporary file, `temp-<pid>.rdb`, and only when it is complete and synced renames it to `dump.rdb`. A rename is atomic, so `dump.rdb` is always a complete snapshot, old or new, and copying it while the server runs is a safe backup method. The persistence strategy module builds backups on that.

`DEBUG RELOAD` saves an RDB and loads it back into the same server, a test of the save and load path that developers use; `DEBUG` commands are not for production, and a later module on debugging names the rest.

```console runnable
$ redis-cli -p 6410 DEBUG RELOAD
OK

$ redis-cli -p 6410 DBSIZE
(integer) 4

$ redis-cli -p 6410 SHUTDOWN NOSAVE
```

```mistakes
- **Copying dump.rdb into a server of an older version.** A server will not load a newer RDB format; check the header.
- **Never testing backups.** Run redis-check-rdb on them, or better, load them into a scratch server.
- **Turning off rdbchecksum to save time.** Corruption then loads silently.
- **Turning off stop-writes-on-bgsave-error without monitoring.** Snapshots can fail for days unnoticed.
```

## Practice

```quiz
id: rf-version
question: The file starts with REDIS0015. What does 0015 mean?
options:
  - The Redis version 15
  - text: The RDB format version
    correct: true
  - The number of databases
  - The compression level
explain: A server loads its own format or older.
```

```quiz
id: rf-checksum
question: What protects an RDB file against corruption?
options:
  - LZF compression
  - text: A CRC64 checksum at the end, verified when it is loaded
    correct: true
  - The header
  - Replication
explain: A server refuses a file whose checksum is wrong.
```

```quiz
id: rf-copy
question: Why is copying dump.rdb while the server runs a safe backup?
options:
  - The server pauses
  - text: The child writes a temporary file and renames it atomically, so dump.rdb is always complete
    correct: true
  - The file is locked
  - It is not safe
explain: Old or new, never half-written.
```

```quiz
id: rf-stopwrites
question: What does stop-writes-on-bgsave-error yes do after a failed BGSAVE?
options:
  - Retries at once
  - text: Refuses writes until a background save succeeds
    correct: true
  - Deletes dump.rdb
  - Nothing
explain: So a broken disk is noticed.
```

```task
id: rf-check
title: Check a backup
goal: |
  Two backups sit in `/home/learner/lab/backups`: `monday.rdb` and `tuesday.rdb`. One is corrupted. Check both with `redis-check-rdb`, and save the name of the good one, `monday.rdb` or `tuesday.rdb`, to `/home/learner/lab/backups/good.txt`.
setup: |
  rm -rf /home/learner/lab/backups
  mkdir -p /home/learner/lab/backups /var/tmp/redis-fixtures
  if [ ! -s /var/tmp/redis-fixtures/rf-check.rdb ]; then
    rm -rf /tmp/mkbk && mkdir -p /tmp/mkbk
    redis-server --port 6413 --save '' --dir /tmp/mkbk --daemonize yes --logfile /tmp/mkbk/log
    i=0; until [ "$(redis-cli -p 6413 PING 2>/dev/null)" = PONG ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
    redis-cli -p 6413 MSET a 1 b 2 c 3 >/dev/null
    redis-cli -p 6413 RPUSH l x y z >/dev/null
    redis-cli -p 6413 SAVE >/dev/null
    redis-cli -p 6413 SHUTDOWN NOSAVE >/dev/null 2>&1 || true
    cp /tmp/mkbk/dump.rdb /var/tmp/redis-fixtures/rf-check.rdb
  fi
  cp /var/tmp/redis-fixtures/rf-check.rdb /home/learner/lab/backups/monday.rdb
  cp /var/tmp/redis-fixtures/rf-check.rdb /home/learner/lab/backups/tuesday.rdb
  printf 'Z' | dd of=/home/learner/lab/backups/tuesday.rdb bs=1 seek=100 conv=notrunc 2>/dev/null
  chown -R learner:learner /home/learner/lab
hints:
  - "`redis-check-rdb ~/lab/backups/monday.rdb | tail -3`"
checks:
  - name: the good backup is named
    run: cat /home/learner/lab/backups/good.txt
    expect: monday.rdb
solution: |
  for f in monday tuesday; do redis-check-rdb ~/lab/backups/$f.rdb | grep -q 'RDB looks OK' && echo $f.rdb; done > ~/lab/backups/good.txt
  cat ~/lab/backups/good.txt
```
