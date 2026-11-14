---
id: cli-special-modes
title: redis-cli's special modes
summary: "The modes that turn redis-cli into another tool: --rdb and --functions-rdb pull a backup from a running server, --replica shows the replication stream, --eval runs a Lua script file, --lru-test simulates a cache, --vset-recall tests vector-set recall, and -c, --tls and --quoted-input connect to clusters, encrypted servers and binary keys."
minutes: 30
objectives:
  - Download a snapshot from a running server with `--rdb`, and its functions with `--functions-rdb`
  - Watch what a primary sends its replicas with `--replica`
  - Run a script file with `--eval`, separating keys from arguments with a comma
  - Say what `--lru-test` and `--vset-recall` measure
  - Name the options for clusters, TLS and quoted input, and where each is taught
sources:
  - title: "Redis CLI"
    url: https://redis.io/docs/latest/develop/tools/cli/
---

## --rdb: a backup over the network

`--rdb file` asks the server for a snapshot the way a replica would, and writes it to a local file. It works against any server you can reach, with no access to its disk:

```console runnable
$ redis-cli --rdb ~/lab/backup.rdb
sending REPLCONF capa eof
sending REPLCONF rdb-only 1
SYNC sent to master, writing bytes of bulk transfer until EOF marker to '/home/learner/lab/backup.rdb'
Transfer finished with success after 3981153 bytes

$ ls -l ~/lab/backup.rdb
-rw-r--r-- 1 learner learner 3981153 Nov 14 11:10 /home/learner/lab/backup.rdb

$ redis-check-rdb ~/lab/backup.rdb | tail -6
[offset 3981153] Checksum OK
[offset 3981153] \o/ RDB looks OK! \o/
[info] 3207 keys read
[info] 0 expires
[info] 0 already expired
[info] 0 subexpires
```

The server forked, wrote the snapshot, and streamed it over the connection; `Transfer finished with success` means the file is whole. `redis-check-rdb` reads it and reports the keys it found, the same 3207. The persistence part does backups properly, and this is one of the ways it uses. `--functions-rdb file` does the same but keeps only the functions, not the keys, which is how to copy a function library from one server to another.

## --replica: the replication stream

`--replica` connects as a replica and prints the commands the primary would send it. Run it in the background, wait until it says it is logging commands, then write:

```console runnable
$ timeout 10 redis-cli --replica > ~/lab/replica.log 2>&1 &

$ until grep -q 'Logging commands' ~/lab/replica.log; do sleep 0.2; done

$ redis-cli SET replicated yes
OK

$ wait

$ cat ~/lab/replica.log
sending REPLCONF capa eof
sending REPLCONF rdb-filter-only 
Full resync with master, discarding bytes of bulk transfer until EOF marker...
Full resync done after 212 bytes. Logging commands from master.
sending REPLCONF ACK 0
"SET","replicated","yes"
```

It announces what it can take (`REPLCONF capa eof`), asks for the snapshot without the keys (`rdb-filter-only` with an empty filter), and waits. The wait is about five seconds, because the primary's `repl-diskless-sync-delay` holds a new full sync that long in case more replicas arrive. Then the snapshot arrives and is discarded (about 200 bytes: the header and no keys), and from then on each write appears as it happens: `"SET","replicated","yes"`. A replica receives exactly this stream. Reads such as `GET` never appear, because replicas only need what changes data, and `REPLCONF ACK` is the replica telling the primary how far it has read. The replication module builds on this.

## --eval: a script from a file

`--eval file key ... , arg ...` sends a Lua script file with `EVAL`, with the keys before a comma and the arguments after:

```console runnable
$ printf 'return redis.call("HGET", KEYS[1], ARGV[1])\n' > ~/lab/get.lua

$ redis-cli --eval ~/lab/get.lua user:4 , name
"Quinn Sato"
```

The comma must stand alone, with spaces around it. `KEYS[1]` is `user:4` and `ARGV[1]` is `name`. `--ldb` added to `--eval` starts the Lua debugger, which the scripting module uses; it stops at a prompt, so it never goes in a script.

## --lru-test and --vset-recall

Two modes are test tools:

- **`--lru-test n`** runs a cache workload against the server: `GET` and `SET` on `n` keys with an 80/20 access pattern, printing hits and misses each second. With a `maxmemory` and an eviction policy set, it shows how well the policy keeps the hot keys. The eviction module runs it.
- **`--vset-recall key`** tests a vector set: it builds query vectors from the set's own elements, runs `VSIM`, and compares the results with an exact search, reporting the **recall**, the share of the true nearest neighbours found. The vector-sets module runs it.

Both run until Ctrl-C at a terminal, so the lessons that use them bound them with `timeout`.

## Clusters, TLS and odd keys

The remaining options are covered where they matter:

- **`-c`** follows `MOVED` and `ASK` redirections, so a command reaches the cluster node that owns the key. The cluster part uses it throughout.
- **`--tls`**, **`--cacert`**, **`--cert`** and **`--key`** connect over TLS, in the security module.
- **`--quoted-input`** reads arguments as quoted strings with escapes such as `"\x00"`, and **`--quoted-pattern`** does the same for `--scan`, for keys with binary bytes in them.
- **`--show-pushes no`** hides RESP3 push messages, such as client-side caching invalidations, which the client-side caching module receives.

```console runnable
$ redis-cli --quoted-input SET '"nul\x00key"' yes
OK

$ redis-cli --scan --quoted-pattern '"nul\x00*"'
"nul\x00key"
```

With `--quoted-input`, an argument in double quotes is read with escapes, so `"nul\x00key"` is the bytes `nul`, a zero byte, and `key`. The single quotes around it are the shell's, to pass the double quotes through. At a terminal the scan prints the key escaped, `"nul\x00key"`. Into a pipe, raw output would stop at the zero byte and print only `nul`, which is one more reason binary keys are best avoided.

```mistakes
- **Using `--rdb` as a substitute for a backup policy.** It is one copy at one moment. The persistence part covers schedules and retention.
- **Forgetting the spaces around the comma in `--eval`.** `user:4,name` is one key. It must be `user:4 , name`.
- **Leaving `--replica` running.** It holds a replica's place on the primary and receives every write.
- **Expecting `-c` on a standalone server to do anything.** Without a cluster there are no redirections to follow.
```

## Practice

```quiz
id: special-rdb
question: What does redis-cli --rdb file do?
options:
  - Restores the file into the server
  - text: Asks the server for a snapshot as a replica would and saves it locally
    correct: true
  - Converts the file to AOF
  - Deletes the server's dump.rdb
explain: It is a backup over the network, needing no access to the server's disk.
```

```quiz
id: special-eval-comma
question: In redis-cli --eval s.lua a b , c d, which are the keys?
options:
  - text: a and b
    correct: true
  - c and d
  - a, b, c and d
  - Only a
explain: Keys come before the lone comma and arguments after it.
```

```task
id: special-rdb-task
title: Pull a backup
goal: |
  Save a snapshot of the server on port 6379 to `~/lab/pulled.rdb` using redis-cli, so that `redis-check-rdb` reads it without errors.
setup: mkdir -p /home/learner/lab
hints:
  - '`redis-cli --rdb ~/lab/pulled.rdb`'
checks:
  - name: pulled.rdb is a valid snapshot
    run: redis-check-rdb /home/learner/lab/pulled.rdb 2>&1 | grep -o 'RDB looks OK!'
    expect: RDB looks OK!
solution: |
  redis-cli --rdb ~/lab/pulled.rdb
```

```task
id: special-eval-task
title: A script from a file
goal: |
  Write a Lua script to `~/lab/incr2.lua` that increments the key it is given by the number it is given, with `INCRBY`, and run it with `redis-cli --eval` to increment `counter:eval` by 5.
setup: |
  mkdir -p /home/learner/lab
  redis-cli SET counter:eval 10 >/dev/null
hints:
  - '`return redis.call("INCRBY", KEYS[1], ARGV[1])`'
  - '`redis-cli --eval ~/lab/incr2.lua counter:eval , 5`'
checks:
  - name: the script uses INCRBY with KEYS and ARGV
    run: grep -c 'INCRBY' /home/learner/lab/incr2.lua && grep -o 'KEYS\[1\]' /home/learner/lab/incr2.lua | head -1
    expect: |
      1
      KEYS[1]
  - name: counter:eval is 15
    run: redis-cli --raw GET counter:eval
    expect: "15"
solution: |
  printf 'return redis.call("INCRBY", KEYS[1], ARGV[1])\n' > ~/lab/incr2.lua
  redis-cli --eval ~/lab/incr2.lua counter:eval , 5
```
