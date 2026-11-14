---
id: dump-restore-and-migrate
title: DUMP, RESTORE, MIGRATE and MOVE
summary: "Move a key's value whole, of any type, without knowing its commands: DUMP serializes it, RESTORE recreates it with its TTL, its idle time or its frequency, MIGRATE moves keys to another server atomically, and MOVE moves a key to another database."
minutes: 30
objectives:
  - Serialize a value with `DUMP` and read the parts of the payload
  - Recreate it with `RESTORE`, with `REPLACE`, `ABSTTL`, `IDLETIME` and `FREQ`
  - Move keys to another server with `MIGRATE`, with `COPY`, `REPLACE`, `KEYS` and `AUTH`
  - Move a key to another database with `MOVE`
  - Say why a DUMP payload from a newer server may not restore on an older one
sources:
  - title: "DUMP"
    url: https://redis.io/docs/latest/commands/dump/
  - title: "RESTORE"
    url: https://redis.io/docs/latest/commands/restore/
  - title: "MIGRATE"
    url: https://redis.io/docs/latest/commands/migrate/
  - title: "MOVE"
    url: https://redis.io/docs/latest/commands/move/
---

## DUMP

`DUMP key` returns the value serialized in the RDB format, the same bytes a snapshot would hold for it:

```console runnable
$ redis-cli SET greeting hello
OK

$ redis-cli DUMP greeting
"\x00\x05hello\x0f\x00x\xf6\xbaz\xcb\x98\xdd\xf2"

$ redis-cli --raw DUMP greeting | od -c | head -3
0000000  \0 005   h   e   l   l   o 017  \0   x 366 272   z 313 230 335
0000020 362  \n
0000022
```

The payload has three parts: the value in RDB encoding (here a type byte 0 for a string, the length 5 and `hello`), the **RDB version** as two bytes (`017 \0`, version 15, little-endian), and a **CRC64 checksum** as eight bytes. The `\n` at the end is redis-cli's, not the payload's. `RESTORE` refuses a payload whose checksum does not match, or whose RDB version is newer than the server understands: a value dumped from 8.10 may not restore on 7.2. The key's TTL is not in the payload.

## RESTORE

`RESTORE key ttl payload` creates a key from a payload. `ttl` is milliseconds, and 0 means no expiry. The payload is binary, so the shell passes it with `-x`:

```console runnable
$ redis-cli --raw DUMP user:1 | head -c -1 > ~/lab/user1.dump

$ redis-cli -x RESTORE user:1:restored 0 < ~/lab/user1.dump
OK

$ redis-cli HGET user:1:restored name
"Tara Fischer"

$ redis-cli -x RESTORE user:1:restored 0 < ~/lab/user1.dump
(error) BUSYKEY Target key name already exists.
```

`head -c -1` drops the newline redis-cli adds after a raw reply, which would otherwise be part of the payload and break the checksum. The second `RESTORE` fails with `BUSYKEY Target key name already exists`. The options:

- **`REPLACE`** overwrites an existing key.
- **`ABSTTL`** makes `ttl` an absolute Unix time in milliseconds instead of a duration.
- **`IDLETIME seconds`** and **`FREQ n`** set the restored key's idle time or access frequency, so eviction treats it like the original.

`-x` can only fill the **last** argument, and here the payload comes before `REPLACE`. `-X tag` fills the argument written as `tag`, wherever it is:

```console runnable
$ redis-cli -X payload RESTORE user:1:restored 60000 payload REPLACE < ~/lab/user1.dump
OK

$ redis-cli TTL user:1:restored
(integer) 60
```

## MIGRATE

`MIGRATE host port key db timeout` moves a key to another server: it dumps it, sends `RESTORE` to the target, and deletes the local key once the target answers OK. It is atomic from the outside: the key is in one place or the other, never both, never neither, unless the timeout hits between the two steps. Start a second server and move a key there:

```console runnable
$ rlab server 6398
server 6398

$ redis-cli MIGRATE 127.0.0.1 6398 user:200 0 5000
OK

$ redis-cli EXISTS user:200
(integer) 0

$ redis-cli -p 6398 HGET user:200 name
"Yara Garcia"
```

The key left this server and arrived on port 6398. The options:

- **`COPY`** leaves the local key in place.
- **`REPLACE`** overwrites the key on the target.
- **`KEYS k1 k2 ...`** moves several keys in one command; the key argument is then an empty string `""`.
- **`AUTH password`** or **`AUTH2 user password`** for a target that needs them.

```console runnable
$ redis-cli MIGRATE 127.0.0.1 6398 "" 0 5000 COPY KEYS user:198 user:199
OK

$ redis-cli -p 6398 DBSIZE
(integer) 3

$ redis-cli EXISTS user:198 user:199
(integer) 2
```

`MIGRATE` is how `redis-cli --cluster reshard` moved keys between cluster nodes before 8.4's atomic slot migration.

## MOVE

`MOVE key db` moves a key to another database on the same server. It returns 0, and moves nothing, if the key already exists there:

```console runnable
$ redis-cli MOVE user:197 4
(integer) 1

$ redis-cli -n 4 HGET user:197 name
"Quinn Brandt"

$ redis-cli EXISTS user:197
(integer) 0
```

```mistakes
- **Saving a DUMP payload with redis-cli's newline on it.** The checksum fails. Strip the newline, or pass the payload with RESP.
- **Expecting DUMP to carry the TTL.** Pass it to RESTORE yourself.
- **Restoring a payload on an older server.** A newer RDB version is refused; dump on the oldest version you need, or migrate by commands.
- **Forgetting `KEYS` needs an empty key argument in MIGRATE.** `MIGRATE host port "" 0 5000 KEYS a b`.
- **Expecting `MOVE` to overwrite.** It returns 0 if the key exists in the target database.
```

## Practice

```quiz
id: dump-ttl
question: You DUMP a key with a TTL of 60 seconds and RESTORE it with ttl 0. What TTL does the new key have?
options:
  - 60 seconds
  - text: None; 0 means no expiry, and DUMP does not carry the TTL
    correct: true
  - Whatever is left of the 60 seconds
  - RESTORE fails
explain: The TTL is the ttl argument you give RESTORE.
```

```quiz
id: migrate-atomic
question: What does MIGRATE do with the local key when the target answers OK?
options:
  - Keeps it
  - text: Deletes it, unless COPY was given
    correct: true
  - Renames it
  - Sets a TTL on it
explain: MIGRATE is a move; COPY makes it a copy.
```

```task
id: migrate-task
title: Move a key to another server
goal: |
  A second server runs on port 6430. Move `product:7` and `product:8` to it in one `MIGRATE`, so that they are no longer on 6379.
setup: |
  if ! redis-cli -p 6430 PING >/dev/null 2>&1; then
    mkdir -p /home/learner/lab/r6430
    redis-server --port 6430 --daemonize yes --dir /home/learner/lab/r6430 --save "" --appendonly no --logfile /home/learner/lab/r6430/log --pidfile /home/learner/lab/r6430/pid
    i=0; until redis-cli -p 6430 PING >/dev/null 2>&1 || [ $i -ge 50 ]; do i=$((i+1)); sleep 0.1; done
  fi
hints:
  - '`MIGRATE 127.0.0.1 6430 "" 0 5000 KEYS product:7 product:8`'
checks:
  - name: both are on 6430
    run: redis-cli -p 6430 --raw EXISTS product:7 product:8
    expect: "2"
  - name: neither is on 6379
    run: redis-cli --raw EXISTS product:7 product:8
    expect: "0"
solution: |
  redis-cli MIGRATE 127.0.0.1 6430 "" 0 5000 KEYS product:7 product:8
```
