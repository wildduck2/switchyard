---
id: config-commands
title: The configuration commands
summary: "Where a server's settings come from: redis.conf, the files it includes, and arguments on the command line, last one winning. Read them with CONFIG GET, change several at once with CONFIG SET, which changes all or none, and save the running settings back to the file with CONFIG REWRITE, which keeps your comments. Then reset the statistics with CONFIG RESETSTAT."
minutes: 35
objectives:
  - Start a server from a config file with includes and command-line overrides, and say which value wins
  - Read settings with CONFIG GET and patterns, and change them with CONFIG SET, several at once
  - Explain which settings can't change at runtime, and what CONFIG SET does with a bad one
  - Save the running settings with CONFIG REWRITE, and reset the statistics with CONFIG RESETSTAT
sources:
  - title: "Redis configuration"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/config/
  - title: "CONFIG SET"
    url: https://redis.io/docs/latest/commands/config-set/
  - title: "CONFIG REWRITE"
    url: https://redis.io/docs/latest/commands/config-rewrite/
  - title: "CONFIG RESETSTAT"
    url: https://redis.io/docs/latest/commands/config-resetstat/
---

## Where settings come from

A server reads its settings, in order, from:

1. Its built-in defaults.
2. The config file named as its first argument, one `name value` per line, and every file that file `include`s, at the place of the `include` line.
3. Its command-line arguments, `--name value`, as if they were lines at the end of the file.

When a setting appears twice, the last one wins. Make a config file that includes a second one, and start a server from it with one more setting on the command line:

```console runnable
$ rlab stop

$ mkdir -p ~/lab/conf /var/lib/rlab/6400 && cd ~/lab/conf

$ printf '# the shop cache\nport 6400\n# memory\nmaxmemory 100mb\nmaxmemory-policy noeviction\ninclude /home/learner/lab/conf/memory.conf\nsave ""\nappendonly no\n' > redis.conf

$ printf 'maxmemory-policy allkeys-lru\n' > memory.conf

$ redis-server ~/lab/conf/redis.conf --daemonize yes --pidfile /var/lib/rlab/6400/pid --logfile /var/lib/rlab/6400/log --dir /var/lib/rlab/6400 --maxmemory 200mb

$ for i in $(seq 50); do [ "$(redis-cli -p 6400 PING 2>/dev/null)" = PONG ] && break; sleep 0.1; done

$ redis-cli -p 6400 CONFIG GET maxmemory maxmemory-policy
1) "maxmemory"
2) "209715200"
3) "maxmemory-policy"
4) "allkeys-lru"

$ redis-cli -p 6400 INFO server | grep config_file
config_file:/home/learner/lab/conf/redis.conf
```

`maxmemory` is 200 MB, 209715200 bytes, from the command line. `maxmemory-policy` is `allkeys-lru`, from the included file, which came after the `noeviction` line. Put `include` lines first in a file if the file should be able to override them, and last if they should win. The pidfile is under `/var/lib/rlab`, so `rlab stop` stops this server too.

## CONFIG GET

`CONFIG GET` takes names, or glob patterns, and answers name and value pairs:

```console runnable
$ redis-cli -p 6400 CONFIG GET 'maxmemory*'
 1) "maxmemory-clients"
 2) "0"
 3) "maxmemory-samples"
 4) "5"
 5) "maxmemory-policy"
 6) "allkeys-lru"
 7) "maxmemory"
 8) "209715200"
 9) "maxmemory-eviction-tenacity"
10) "10"

$ redis-cli -p 6400 CONFIG GET '*' | paste - - | wc -l
230

$ redis-cli -p 6400 CONFIG GET slaveof replicaof
1) "replicaof"
2) ""
3) "slaveof"
4) ""
```

The server has about 230 settings, the modules' included. Some have an old name and a new one, such as `slaveof` and `replicaof`, and `CONFIG GET` answers to both. Sizes come back in bytes, whatever unit the file used.

## CONFIG SET

`CONFIG SET` changes settings on the running server, at once, for every client. Since Redis 7.0, it takes several pairs, and applies all of them or none:

```console runnable
$ redis-cli -p 6400 CONFIG SET maxmemory 300mb timeout 600
OK

$ redis-cli -p 6400 CONFIG SET maxmemory 1gb nosuch-setting 1
(error) ERR Unknown option or number of arguments for CONFIG SET - 'nosuch-setting'

$ redis-cli -p 6400 CONFIG GET maxmemory timeout
1) "maxmemory"
2) "314572800"
3) "timeout"
4) "600"

$ redis-cli -p 6400 CONFIG SET hz 900
OK

$ redis-cli -p 6400 CONFIG GET hz
1) "hz"
2) "500"

$ redis-cli -p 6400 CONFIG SET daemonize no
(error) ERR CONFIG SET failed (possibly related to argument 'daemonize') - can't set immutable config
```

- The unknown setting made the whole command fail, and `maxmemory` kept 300 MB: changing several settings that only make sense together is safe.
- `hz` was accepted, and clamped to its maximum of 500.
- `daemonize` is **immutable**: it can only be set when the server starts. So are `databases`, `unixsocket`, `cluster-enabled` and others; the error says so. Most settings can change, even `port`, which moves the listening socket.

## CONFIG REWRITE

`CONFIG SET` changes only the running server: a restart goes back to the file. `CONFIG REWRITE` writes the running settings into the config file the server started from:

```console runnable
$ redis-cli -p 6400 CONFIG SET maxmemory-policy volatile-lru
OK

$ redis-cli -p 6400 CONFIG REWRITE
OK

$ cat ~/lab/conf/redis.conf
# the shop cache
port 6400
# memory
maxmemory 300mb
maxmemory-policy volatile-lru
include /home/learner/lab/conf/memory.conf
save ""
appendonly no

# Generated by CONFIG REWRITE
timeout 600
hz 500
dir "/var/lib/rlab/6400"
daemonize yes
pidfile "/var/lib/rlab/6400/pid"
latency-tracking-info-percentiles 50 99 99.9
logfile "/var/lib/rlab/6400/log"
user default on nopass sanitize-payload ~* &* +@all

$ cat ~/lab/conf/memory.conf
maxmemory-policy allkeys-lru
```

The rewrite keeps the file's comments and order, and changes lines in place: `maxmemory` and `maxmemory-policy` now have the running values. Settings the file didn't have are added at the end, after `# Generated by CONFIG REWRITE`: `timeout`, `hz`, and the command-line ones. But the rewrite never looks into included files, and that bites here: `memory.conf` still says `allkeys-lru`, and its `include` comes after the rewritten `maxmemory-policy volatile-lru` line, so at the next start the included value wins, and the change is lost. Keep each setting in one file, or check included files after a rewrite. The rewrite also wrote the `default` user, since without an ACL file, users live in `redis.conf`, as the [[security-and-acls]] module showed. A server started without a config file can't rewrite one.

## CONFIG RESETSTAT

`CONFIG RESETSTAT` zeroes the counters in `INFO`: commands, hits and misses, errors, the command statistics and latency statistics. It doesn't touch the data or the settings:

```console runnable
$ redis-cli -p 6400 SET a 1 > /dev/null; redis-cli -p 6400 GET a > /dev/null; redis-cli -p 6400 GET missing > /dev/null

$ redis-cli -p 6400 INFO stats | grep -E '^(total_commands_processed|keyspace_hits|keyspace_misses)'
total_commands_processed:17
keyspace_hits:1
keyspace_misses:1

$ redis-cli -p 6400 CONFIG RESETSTAT
OK

$ redis-cli -p 6400 INFO stats | grep -E '^(total_commands_processed|keyspace_hits|keyspace_misses)'
total_commands_processed:1
keyspace_hits:0
keyspace_misses:0

$ redis-cli -p 6400 DBSIZE
(integer) 1

$ cd ~ && rlab stop
```

Reset the statistics before a measurement, so the numbers count only what you're measuring: the observability module, next in this part, relies on it. `CONFIG HELP` lists the subcommands.

```quiz
id: cc-order
question: "maxmemory is 100mb in redis.conf, and the server starts with --maxmemory 200mb. What does CONFIG GET maxmemory answer?"
options:
  - "100 MB"
  - text: "200 MB, in bytes: command-line arguments come after the file, and the last value wins"
    correct: true
  - "An error: the setting is given twice"
  - "300 MB"
explain: "An include counts at the place of its line."
```

```quiz
id: cc-atomic
question: "CONFIG SET maxmemory 1gb nosuch 1 is sent. What happens to maxmemory?"
options:
  - "It becomes 1 GB"
  - text: "Nothing: an unknown setting fails the whole command"
    correct: true
  - "It becomes 0"
  - "The server restarts"
explain: "Since Redis 7.0, CONFIG SET applies all its pairs or none."
```

```quiz
id: cc-immutable
question: "CONFIG SET daemonize no answers can't set immutable config. Why?"
options:
  - "daemonize needs a password"
  - text: "Some settings only take effect at startup, so they can't change at runtime"
    correct: true
  - "The setting is unknown"
  - "Only replicas can change it"
explain: "databases, unixsocket and cluster-enabled are others."
```

```quiz
id: cc-rewrite
question: "What does CONFIG REWRITE do to the config file?"
options:
  - "Replaces it with the defaults"
  - text: "Writes the running settings into it, keeping comments, changing lines in place, and adding the rest at the end"
    correct: true
  - "Deletes settings set on the command line"
  - "Writes a new file next to it"
explain: "It never touches included files, so a setting that also lives in one, after the rewritten line, wins at the next start."
```

```quiz
id: cc-resetstat
question: "What does CONFIG RESETSTAT reset?"
options:
  - "The data"
  - "The settings"
  - text: "The INFO counters: commands, hits and misses, errors, command and latency statistics"
    correct: true
  - "The ACL log"
explain: "Reset before a measurement, so the numbers count only it."
```

```task
id: cc-live
title: Change two settings at once
goal: |
  A server runs on 6400. Without restarting it, set its memory limit to 64 MB and its eviction policy to `allkeys-lfu`, in one command.
setup: |
  rlab stop > /dev/null 2>&1
  rlab server 6400 > /dev/null
hints:
  - "`CONFIG SET` takes several name and value pairs."
checks:
  - name: both settings changed
    run: "for n in maxmemory maxmemory-policy; do redis-cli -p 6400 CONFIG GET $n | tail -1; done | paste -sd ' '"
    expect: 67108864 allkeys-lfu
solution: |
  redis-cli -p 6400 CONFIG SET maxmemory 64mb maxmemory-policy allkeys-lfu
```

```task
id: cc-persist
title: Keep a change across restarts
goal: |
  A server on 6400 runs from the config file `~/lab/cfg/redis.conf`. Set its `timeout` to 120 seconds, and make the change survive a restart.
setup: |
  rlab stop > /dev/null 2>&1
  mkdir -p /home/learner/lab/cfg /var/lib/rlab/6400
  printf 'port 6400\nsave ""\nappendonly no\n' > /home/learner/lab/cfg/redis.conf
  redis-server /home/learner/lab/cfg/redis.conf --daemonize yes --pidfile /var/lib/rlab/6400/pid --logfile /var/lib/rlab/6400/log --dir /var/lib/rlab/6400
  i=0; until [ "$(redis-cli -p 6400 PING 2>/dev/null)" = PONG ] || [ $i -ge 50 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`CONFIG SET timeout 120`, then `CONFIG REWRITE`."
checks:
  - name: the server and the file agree
    run: "echo \"$(redis-cli -p 6400 CONFIG GET timeout | tail -1) $(grep -c '^timeout 120$' ~/lab/cfg/redis.conf)\""
    expect: 120 1
solution: |
  redis-cli -p 6400 CONFIG SET timeout 120
  redis-cli -p 6400 CONFIG REWRITE
```
