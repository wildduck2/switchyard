---
id: repairing
title: Truncated and damaged AOFs
summary: "A crash or a full disk can leave the last command half written. See the server load a truncated tail anyway with aof-load-truncated, check the files with redis-check-aof, and repair a damaged log with --fix, keeping a copy first and counting what the repair dropped."
minutes: 25
objectives:
  - Explain how an AOF ends up truncated, and what `aof-load-truncated` does
  - Check an AOF directory with `redis-check-aof`
  - Repair a damaged incremental file with `redis-check-aof --fix`, after backing it up
  - Know `aof-load-corrupt-tail-max-size`
sources:
  - title: "Redis persistence"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/persistence/
---

## A truncated tail

If the machine dies or the disk fills while Redis is appending, the last command in the incremental file can be cut short. Make that happen on a private server: three writes, a clean stop, then three bytes cut off the end of the file:

```console runnable
$ redis-cli -p 6420 SHUTDOWN NOSAVE 2> /dev/null; rm -rf ~/lab/aof && mkdir -p ~/lab/aof && redis-server --port 6420 --save '' --appendonly yes --dir ~/lab/aof --logfile ~/lab/aof/log --daemonize yes; until [ "$(redis-cli -p 6420 PING 2> /dev/null)" = PONG ]; do sleep 0.1; done

$ redis-cli -p 6420 SET a 1 > /dev/null; redis-cli -p 6420 SET b 2 > /dev/null; redis-cli -p 6420 SET c 3 > /dev/null; redis-cli -p 6420 SHUTDOWN NOSAVE

$ f=~/lab/aof/appendonlydir/appendonly.aof.1.incr.aof; truncate -s $(( $(stat -c %s $f) - 3 )) $f

$ redis-check-aof ~/lab/aof/appendonlydir/appendonly.aof.manifest | tail -3
0x              65: Expected to read 3 bytes, got 0 bytes
AOF analyzed: filename=appendonly.aof.1.incr.aof, size=101, ok_up_to=77, ok_up_to_line=26, diff=24
AOF appendonly.aof.1.incr.aof is not valid. Use the --fix option to try fixing it.
```

`redis-check-aof`, given the manifest, checks every file it lists. It found the last command incomplete: the file is valid up to byte 77, and the 24 bytes after it are a partial `SET c 3`.

## aof-load-truncated

A server started on this directory still starts:

```console runnable
$ redis-server --port 6420 --save '' --appendonly yes --dir ~/lab/aof --logfile ~/lab/aof/log --daemonize yes; until [ "$(redis-cli -p 6420 PING 2> /dev/null)" = PONG ]; do sleep 0.1; done

$ redis-cli -p 6420 MGET a b c
1) "1"
2) "2"
3) (nil)

$ grep -E 'Truncating the AOF|loaded anyway' ~/lab/aof/log
1180991:M 13 Nov 2026 17:12:08.230 # !!! Truncating the AOF appendonly.aof.1.incr.aof at offset 77 !!!
1180991:M 13 Nov 2026 17:12:08.230 # AOF appendonlydir/appendonly.aof.1.incr.aof loaded anyway because aof-load-truncated is enabled

$ redis-cli -p 6420 SHUTDOWN NOSAVE
```

With `aof-load-truncated yes`, the default, a log that is fine except for an incomplete **last** command is cut at the last whole command and loaded, and the server says so loudly in its log. The half-written `SET c 3` is gone, which is what a crash at that moment would mean anyway. With `no`, the server refuses to start and waits for a person.

## Damage in the middle

Damage anywhere else is different: the bytes after it may be good commands, and silently dropping them would lose acknowledged writes. The server refuses to start:

```console runnable
$ rm -rf ~/lab/aof && mkdir -p ~/lab/aof && redis-server --port 6420 --save '' --appendonly yes --dir ~/lab/aof --logfile ~/lab/aof/log --daemonize yes; until [ "$(redis-cli -p 6420 PING 2> /dev/null)" = PONG ]; do sleep 0.1; done

$ for i in 1 2 3 4 5; do redis-cli -p 6420 SET k$i v$i > /dev/null; done; redis-cli -p 6420 SHUTDOWN NOSAVE

$ f=~/lab/aof/appendonlydir/appendonly.aof.1.incr.aof; printf 'X' | dd of=$f bs=1 seek=56 conv=notrunc 2> /dev/null

$ redis-server --port 6420 --save '' --appendonly yes --dir ~/lab/aof --logfile ~/lab/aof/log --daemonize yes; sleep 1; redis-cli -p 6420 PING; grep -m1 'Bad file format' ~/lab/aof/log | cut -c1-150
Could not connect to Redis at 127.0.0.1:6420: Connection refused
1181024:M 13 Nov 2026 17:12:08.319 # Bad file format reading the append only file appendonlydir/appendonly.aof.1.incr.aof at offset 52.          make 
```

The log's message, shown cut short here, goes on to suggest backing up the file, then running `redis-check-aof --fix`, or raising `aof-load-corrupt-tail-max-size`.

## Repairing with --fix

`--fix` truncates the file at the first bad byte, discarding everything from there on. Copy the directory first, then repair, then compare:

```console runnable
$ cp -r ~/lab/aof/appendonlydir ~/lab/aof/appendonlydir.bak

$ yes | redis-check-aof --fix ~/lab/aof/appendonlydir/appendonly.aof.manifest | tail -3
This will shrink the AOF appendonly.aof.1.incr.aof from 168 bytes, with 116 bytes, to 52 bytes
Continue? [y/N]: Successfully truncated AOF appendonly.aof.1.incr.aof
All AOF files and manifest are valid

$ redis-server --port 6420 --save '' --appendonly yes --dir ~/lab/aof --logfile ~/lab/aof/log --daemonize yes; i=0; until [ "$(redis-cli -p 6420 PING 2> /dev/null)" = PONG ] || [ $i -ge 50 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 6420 DBSIZE
(integer) 1

$ redis-cli -p 6420 SHUTDOWN NOSAVE
```

The server starts again, but with only the commands before the damage: one key of five. `--fix` asks for confirmation, answered here by `yes`. The other four writes are still in the backup copy, and the lost commands can be read from it with an editor and replayed by hand if they matter. That is why the copy comes first. `aof-load-corrupt-tail-max-size`, 0 by default, lets the server itself discard a damaged tail of up to that many bytes when it loads, for damage that is known to be confined to the end.

```mistakes
- **Running redis-check-aof --fix without a copy.** It discards everything after the damage, for good.
- **Turning off aof-load-truncated.** A routine crash then leaves a server that will not start until someone intervenes.
- **Assuming --fix recovers data.** It removes the damaged part and everything after it; it does not repair commands.
- **Checking one file instead of the manifest.** Give redis-check-aof the manifest so it checks every file in order.
```

## Practice

```quiz
id: rp-truncated
question: The last command in the incremental AOF is cut short. What does a server with default settings do?
options:
  - Refuses to start
  - text: Drops the incomplete command, loads the rest, and logs a warning
    correct: true
  - Loads nothing
  - Repairs the command
explain: aof-load-truncated is yes by default.
```

```quiz
id: rp-middle
question: Why does the server refuse an AOF damaged in the middle?
options:
  - It cannot read it at all
  - text: Commands after the damage may be valid, acknowledged writes; dropping them silently would lose data
    correct: true
  - The checksum fails
  - The manifest is wrong
explain: A person decides, with redis-check-aof.
```

```quiz
id: rp-fix
question: What does redis-check-aof --fix do?
options:
  - Rewrites damaged commands
  - text: Truncates the file at the first bad byte, discarding the rest
    correct: true
  - Restores from the base file
  - Runs BGREWRITEAOF
explain: Back up first.
```

```task
id: rp-task
title: Repair a log
goal: |
  `/home/learner/lab/broken-aof` holds an AOF directory, `appendonlydir`, whose incremental file is damaged. Keep a copy of the damaged directory as `/home/learner/lab/broken-aof/appendonlydir.bak`, then repair the original with `redis-check-aof --fix` so that it checks as valid.
setup: |
  redis-cli -p 6423 SHUTDOWN NOSAVE >/dev/null 2>&1 || true
  rm -rf /home/learner/lab/broken-aof
  mkdir -p /home/learner/lab/broken-aof /var/tmp/redis-fixtures
  if [ ! -d /var/tmp/redis-fixtures/rp-task56 ]; then
    rm -rf /tmp/mkaof && mkdir -p /tmp/mkaof
    redis-server --port 6423 --save '' --appendonly yes --dir /tmp/mkaof --logfile /tmp/mkaof/log --daemonize yes
    i=0; until [ "$(redis-cli -p 6423 PING 2>/dev/null)" = PONG ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
    for i in 1 2 3 4 5; do redis-cli -p 6423 SET k$i v$i >/dev/null; done
    redis-cli -p 6423 SHUTDOWN NOSAVE >/dev/null 2>&1 || true
    printf 'X' | dd of=/tmp/mkaof/appendonlydir/appendonly.aof.1.incr.aof bs=1 seek=56 conv=notrunc 2>/dev/null
    cp -r /tmp/mkaof/appendonlydir /var/tmp/redis-fixtures/rp-task56
  fi
  cp -r /var/tmp/redis-fixtures/rp-task56 /home/learner/lab/broken-aof/appendonlydir
  chown -R learner:learner /home/learner/lab
hints:
  - "`cp -r ~/lab/broken-aof/appendonlydir ~/lab/broken-aof/appendonlydir.bak`"
  - "`yes | redis-check-aof --fix ~/lab/broken-aof/appendonlydir/appendonly.aof.manifest`"
checks:
  - name: the original now checks as valid
    run: redis-check-aof /home/learner/lab/broken-aof/appendonlydir/appendonly.aof.manifest | tail -1
    expect: All AOF files and manifest are valid
  - name: the damaged copy was kept
    run: redis-check-aof /home/learner/lab/broken-aof/appendonlydir.bak/appendonly.aof.manifest | grep -c 'is not valid'
    expect: "1"
solution: |
  cp -r ~/lab/broken-aof/appendonlydir ~/lab/broken-aof/appendonlydir.bak
  yes | redis-check-aof --fix ~/lab/broken-aof/appendonlydir/appendonly.aof.manifest
```
