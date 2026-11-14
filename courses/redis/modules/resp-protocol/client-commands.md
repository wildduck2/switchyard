---
id: client-commands
title: Managing connections with CLIENT
summary: "Look after connections from the server's side: identify one with CLIENT ID, SETNAME, GETNAME and SETINFO, inspect them with CLIENT INFO and CLIENT LIST, end them with CLIENT KILL, wake a blocked one with CLIENT UNBLOCK, hold traffic with CLIENT PAUSE and UNPAUSE, change a connection's behaviour with NO-EVICT, NO-TOUCH and REPLY, and start over with RESET or leave with QUIT."
minutes: 35
objectives:
  - Identify connections with `CLIENT ID`, `SETNAME`, `GETNAME` and `SETINFO`
  - Read `CLIENT INFO` and `CLIENT LIST`, and filter the list
  - End connections with `CLIENT KILL`, and wake blocked ones with `CLIENT UNBLOCK`
  - Hold writes or all traffic with `CLIENT PAUSE`, and release it with `CLIENT UNPAUSE`
  - Use `CLIENT NO-EVICT`, `CLIENT NO-TOUCH` and `CLIENT REPLY`
  - Reset a connection with `RESET`, and close it with `QUIT`
sources:
  - title: "Redis client handling"
    url: https://redis.io/docs/latest/develop/reference/clients/
  - title: "CLIENT LIST"
    url: https://redis.io/docs/latest/commands/client-list/
  - title: "CLIENT PAUSE"
    url: https://redis.io/docs/latest/commands/client-pause/
---

## Who is connected

Every connection has a numeric id, `CLIENT ID`; `CLIENT SETNAME` gives it a name, `CLIENT GETNAME` reads it back, and `CLIENT SETINFO` records the client library, so operators can tell connections apart. Since these belong to one connection, the commands go through one piped `redis-cli`:

```console runnable
$ printf 'CLIENT ID\nCLIENT SETNAME report-worker\nCLIENT GETNAME\nCLIENT SETINFO LIB-NAME mylib\nCLIENT SETINFO LIB-VER 1.0\nCLIENT INFO\n' | redis-cli | tr ' ' '\n' | grep -E '^[0-9]+$|^report|^OK$|^(id|name|db|cmd|lib-name|lib-ver)='
12
OK
report-worker
OK
OK
id=12
name=report-worker
db=0
cmd=client|info
lib-name=mylib
lib-ver=1.0
```

`CLIENT INFO` describes the current connection, one `key=value` field per property. The ones worth knowing: `addr` the client's address, `name`, `age` and `idle` in seconds, `db`, `flags` (`N` normal, `S` replica, `M` primary, `P` subscriber, `x` in a transaction, `b` blocked), `qbuf` and `omem` the input and output buffers, `cmd` the last command, `user`, and `resp` the protocol. `CLIENT LIST` prints one such line for every connection, filtered with `TYPE normal|replica|pubsub|master`, `ID`, `USER`, `ADDR` or `LADDR`:

```console runnable
$ redis-cli CLIENT LIST TYPE normal | sed 's/ qbuf.*cmd=/ ... cmd=/'
id=13 addr=127.0.0.1:35188 laddr=127.0.0.1:6379 fd=24 name= age=0 idle=0 flags=N db=0 sub=0 psub=0 ssub=0 multi=-1 watch=0 ... cmd=client|list user=default redir=-1 resp=2 lib-name= lib-ver= io-thread=0 tot-net-in=48 tot-net-out=0 tot-cmds=0 read-events=1 avg-pipeline-len-sum=1 avg-pipeline-len-cnt=1
```

The listing included itself. On a real server `CLIENT LIST` shows each application instance, its idle time and its buffers, the first place to look when connections pile up or memory grows.

## KILL and UNBLOCK

`CLIENT KILL` ends connections by `ID`, `ADDR`, `LADDR`, `USER`, `TYPE`, `MAXAGE` or `SKIPME`, and returns how many. `CLIENT UNBLOCK id [TIMEOUT|ERROR]` wakes a connection blocked in a command like `BLPOP` ([[lists]]), as if its timeout passed or with an error. A blocked client in the background:

```console runnable
$ (timeout 10 redis-cli BLPOP emptyq 0 < /dev/null > blocked.out 2>&1 &); until redis-cli CLIENT LIST | grep -q 'cmd=blpop'; do sleep 0.1; done

$ id=$(redis-cli CLIENT LIST | grep 'cmd=blpop' | sed 's/^id=\([0-9]*\).*/\1/'); redis-cli CLIENT UNBLOCK $id ERROR; sleep 0.3; cat blocked.out
(integer) 1
UNBLOCKED client unblocked via CLIENT UNBLOCK

$ (timeout 10 redis-cli BLPOP emptyq 0 < /dev/null > killed.out 2>&1 &); until redis-cli CLIENT LIST | grep -q 'cmd=blpop'; do sleep 0.1; done

$ id=$(redis-cli CLIENT LIST | grep 'cmd=blpop' | sed 's/^id=\([0-9]*\).*/\1/'); redis-cli CLIENT KILL ID $id; sleep 0.3; cat killed.out
(integer) 1
Error: Server closed the connection

$ redis-cli CLIENT KILL ID 99999
(integer) 0
```

## PAUSE and UNPAUSE

`CLIENT PAUSE ms [WRITE|ALL]` holds commands from other clients for a time: `WRITE` holds only writes (and some commands that may write), `ALL` holds everything. Operators use it for a clean failover: pause writes, let a replica catch up, switch over. `CLIENT UNPAUSE` ends it early:

```console runnable
$ redis-cli CLIENT PAUSE 1000 WRITE
OK

$ s=$(date +%s%N); redis-cli GET greet > /dev/null; m=$(date +%s%N); redis-cli SET greet x > /dev/null; e=$(date +%s%N); echo "read $(( (m - s) / 1000000 )) ms, write $(( (e - m) / 1000000 )) ms"
read 3 ms, write 1030 ms

$ redis-cli CLIENT PAUSE 5000 ALL; (redis-cli PING > ping.out &); sleep 0.3; redis-cli CLIENT UNPAUSE; sleep 0.2; cat ping.out
OK
OK
PONG
```

The read went straight through and the write waited for the pause. The `PING` waited until `UNPAUSE`, not the full five seconds.

## NO-EVICT, NO-TOUCH and REPLY

Three switches change how the server treats one connection:

- `CLIENT NO-EVICT on` exempts it from being disconnected when client memory hits its limit, for an admin connection.
- `CLIENT NO-TOUCH on` makes its reads leave keys' last-access time alone, so a monitoring tool does not keep keys alive under an LRU policy.
- `CLIENT REPLY OFF|ON|SKIP` stops replies, for fire-and-forget writes; `SKIP` drops just the next one.

```console runnable
$ redis-cli SET watched v > /dev/null; sleep 2; printf 'CLIENT NO-TOUCH on\nGET watched\nOBJECT IDLETIME watched\n' | redis-cli
OK
"v"
(integer) 2

$ redis-cli GET watched > /dev/null; redis-cli OBJECT IDLETIME watched
(integer) 0

$ printf 'CLIENT REPLY OFF\r\nSET r1 1\r\nSET r2 2\r\nCLIENT REPLY ON\r\nGET r2\r\n' | nc -N -w 2 localhost 6379 | sed -n l
+OK\r$
$1\r$
2\r$
```

The `NO-TOUCH` read left the idle time at 2 seconds; an ordinary read reset it. With replies off, the two `SET`s ran silently. `redis-cli` waits for a reply to each command, so `CLIENT REPLY` is shown through `nc`.

## RESET and QUIT

`RESET` returns a connection to its fresh state: database 0, no name, out of any transaction, subscription or tracking, RESP2, not authenticated as anyone but the default user. Connection pools use it before reusing a connection. `QUIT` asks the server to close it after replying:

```console runnable
$ printf 'SELECT 2\nCLIENT SETNAME temp\nRESET\nCLIENT INFO\n' | redis-cli | tr ' ' '\n' | grep -E '^RESET$|^(name|db)='
RESET
name=
db=0

$ printf 'PING\r\nQUIT\r\nPING\r\n' | nc -N -w 2 localhost 6379 | sed -n l
+PONG\r$
+OK\r$
```

The second `PING` was never answered. `QUIT` is deprecated in favour of simply closing the socket, which clients do.

```mistakes
- **Leaving connections unnamed.** CLIENT LIST is far easier to read with names; clients set them with SETNAME or HELLO.
- **Using CLIENT PAUSE ALL in production for long.** Every client stalls, reads included.
- **Testing CLIENT REPLY with redis-cli.** It waits for replies that never come; use nc or a client.
- **Killing by ADDR when the client reconnects.** It gets a new port; kill by USER, ID or name pattern.
```

## Practice

```quiz
id: cc-pause
question: CLIENT PAUSE 2000 WRITE is in effect. What happens to a GET?
options:
  - It waits 2 seconds
  - text: It runs at once
    correct: true
  - It fails
  - It is queued until UNPAUSE
explain: WRITE pauses only writes.
```

```quiz
id: cc-notouch
question: What does CLIENT NO-TOUCH on protect against?
options:
  - Eviction of the client
  - text: Reads from this connection updating keys' last-access time
    correct: true
  - Writes
  - Expiry
explain: Monitoring reads should not keep keys warm.
```

```quiz
id: cc-reset
question: What does RESET do to a connection on database 3 named worker in a transaction?
options:
  - Closes it
  - text: Back to database 0, no name, no transaction
    correct: true
  - Flushes database 3
  - Nothing outside a transaction
explain: Pools reset connections before reuse.
```

```task
id: cc-kill
title: End a blocked client
goal: |
  A background connection named `stuck` is blocked on `BLPOP` of an empty list. Find its id from `CLIENT LIST` and end the connection with `CLIENT KILL`, so that no connection named `stuck` remains.
setup: |
  for id in $(redis-cli CLIENT LIST | grep 'name=stuck' | sed 's/^id=\([0-9]*\).*/\1/'); do redis-cli CLIENT KILL ID $id >/dev/null; done
  (printf 'CLIENT SETNAME stuck\nBLPOP never 0\n' | timeout 120 redis-cli > /dev/null 2>&1 &)
  i=0; until redis-cli CLIENT LIST | grep -q 'name=stuck.*cmd=blpop' || [ $i -ge 50 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - "`redis-cli CLIENT LIST | grep name=stuck`"
  - "`redis-cli CLIENT KILL ID <id>`"
checks:
  - name: no stuck connection remains
    run: redis-cli CLIENT LIST | grep -c 'name=stuck'
    expect: "0"
solution: |
  for id in $(redis-cli CLIENT LIST | grep 'name=stuck' | sed 's/^id=\([0-9]*\).*/\1/'); do redis-cli CLIENT KILL ID $id; done
```
