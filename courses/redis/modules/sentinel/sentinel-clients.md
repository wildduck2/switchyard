---
id: sentinel-clients
title: Clients that ask Sentinel
summary: "Find the primary the way the Sentinel client specification says: ask the Sentinels in turn, check the answer with ROLE, start over on a broken connection or a READONLY error, and listen for +switch-master. See Sentinel disconnect clients on purpose, restart a Sentinel from its file, and keep a node-redis program counting through a primary that freezes."
minutes: 45
objectives:
  - Find the primary through a list of Sentinels, skipping the ones that don't answer, and confirm it with ROLE
  - Explain why Sentinel disconnects clients when it reconfigures a server, and what a client does next
  - Pick replicas for reads from SENTINEL REPLICAS
  - Connect a node-redis program through createSentinel, and watch its commands wait out a failover and continue on the new primary
sources:
  - title: "Sentinel client spec"
    url: https://redis.io/docs/latest/develop/reference/sentinel-clients/
---

## Why clients ask

A client configured with the primary's address, `127.0.0.1:6379`, breaks at the first failover: the address it knows now belongs to a replica, or to nothing. A **Sentinel client** is configured with two other things instead: the addresses of some Sentinels, and the **name** of the primary, `mymaster`. It asks a Sentinel where the primary is, and asks again when something goes wrong.

The steps are written down in the **Sentinel client specification** on the Redis site, so that every client library behaves the same. This lesson walks through them by hand with `redis-cli`, then lets node-redis do them.

Start a clean set. As in the first lesson, 6380 gets the best priority, so you know which replica wins the first failover:

```console runnable
$ rlab stop

$ redis-cli REPLICAOF NO ONE
OK

$ redis-cli CONFIG REWRITE
OK

$ rlab replicas 2
replica 6380
replica 6381

$ redis-cli -p 6380 CONFIG SET replica-priority 10
OK

$ rlab sentinel 3
sentinel 26379
sentinel 26380
sentinel 26381
```

## Step 1: ask the Sentinels in turn

The client has a list of Sentinels, `26379`, `26380` and `26381` here. It connects to the first one, with a short timeout, a few hundred milliseconds, and asks `SENTINEL GET-MASTER-ADDR-BY-NAME`. If that Sentinel doesn't answer, or answers with a null because it doesn't know the name, the client tries the next one.

Stop the first Sentinel the hard way, with `kill -9`, as if its machine had died:

```console runnable
$ kill -9 $(cat /var/lib/rlab/26379/pid)

$ redis-cli -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster
Could not connect to Redis at 127.0.0.1:26379: Connection refused

$ redis-cli -p 26380 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster
1) "127.0.0.1"
2) "6379"
```

The specification adds one more rule: move the Sentinel that answered to the front of the list, so the next lookup asks it first instead of waiting for the dead one again.

## Step 2: check the answer with ROLE

A Sentinel can be wrong. One that was cut off from the others during a failover still gives the old primary until it hears about the new one. So the client connects to the address and asks the server itself:

```console runnable
$ redis-cli -p 6379 ROLE | head -1
master
```

`ROLE` answers `master` only on a primary. Anything else means the Sentinel's answer is stale: the client goes back to step 1 and asks again, perhaps another Sentinel. Without this check, a client could write to an old primary that's about to be turned into a replica, and lose those writes when it is.

## Step 3: start over when the connection breaks

From then on, the client uses the connection until something goes wrong: the connection drops, a command times out, or a write answers `READONLY`, which means the server became a replica. Each of those sends it back to step 1.

Sentinel helps with the first one on purpose. Every time it changes a server's role, promoting it or turning it into a replica, it sends `CLIENT KILL TYPE normal` and `CLIENT KILL TYPE pubsub` to that server, in the same transaction as the `REPLICAOF` and the `CONFIG REWRITE`. Every client of that server loses its connection, and has to ask again, even a client that was waiting quietly and would never have noticed.

Put such a client on the primary: one blocked on an empty list, with no timeout. It runs in the background, and writes what happens to it into a file:

```console runnable
$ ( (redis-cli BLPOP jobs 0 < /dev/null > ~/blocked.txt 2>&1; echo "exit status $?" >> ~/blocked.txt) & )
```

Now fail over, asking a Sentinel that's still running, and wait until the old primary is a replica:

```console runnable
$ redis-cli -p 26380 SENTINEL FAILOVER mymaster
OK

$ i=0; until [ "$(redis-cli ROLE | head -1)" = slave ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done; redis-cli ROLE | head -3
slave
127.0.0.1
6380

$ cat ~/blocked.txt
Error: Server closed the connection
exit status 1
```

The failover worked with one Sentinel of three stopped: two are a majority. The blocked client was cut off when Sentinel turned 6379 into a replica. A real client would now ask a Sentinel again and get 6380.

## A Sentinel comes back

Start the stopped Sentinel again, from its own file:

```console runnable
$ redis-sentinel /var/lib/rlab/26379/sentinel.conf

$ i=0; until [ "$(redis-cli -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | tail -1)" = 6380 ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster
1) "127.0.0.1"
2) "6380"

$ grep -E 'config-update-from|switch-master' /var/lib/rlab/26379/log | cut -d ' ' -f 5,7-
21:13:35.740 +config-update-from sentinel 079635ac4cb21b8a87dc89f6d2d816460ccb71df 127.0.0.1 26381 @ mymaster 127.0.0.1 6379
21:13:35.740 +switch-master mymaster 127.0.0.1 6379 127.0.0.1 6380
```

Its file still named 6379, the primary when it stopped. Its file also listed the other Sentinels, so it reconnected to them; their hello messages carried a newer configuration epoch for `mymaster`, and `+config-update-from` is it taking their configuration. This is the window step 2 protects against: for a moment after it started, this Sentinel answered 6379.

## Step 4: keep the list fresh, and listen

Two more things a good client does:

- **Refresh its list of Sentinels.** `SENTINEL SENTINELS mymaster` on any Sentinel lists the others, so a client can learn about Sentinels added after it was configured. The specification says to add them to the list, not to replace the configured ones.
- **Subscribe to `+switch-master`** on a Sentinel. Then it learns about a failover the moment it ends, instead of at its next error. The payload is the name, the old address and the new one.

Leave a subscriber listening on 26381, writing to a file, for the next failover:

```console runnable
$ (redis-cli -p 26381 SUBSCRIBE +switch-master < /dev/null > ~/switches.txt 2>&1 &)
```

## Replicas for reads

A client that reads from replicas finds them through `SENTINEL REPLICAS`, and skips the ones Sentinel flags as `s_down`, `o_down` or `disconnected`:

```console runnable
$ redis-cli -p 26380 SENTINEL REPLICAS mymaster | paste - - | awk '$1 == "name" || $1 == "flags"'
name	127.0.0.1:6379
flags	slave
name	127.0.0.1:6381
flags	slave
```

Both are fine. As for the primary, the client confirms with `ROLE` that each one is a replica, and starts over after a failover, since a replica it was reading from may now be the primary.

## node-redis: createSentinel

node-redis does all of this in `createSentinel`. Make a project, as in the other TypeScript lessons:

```console runnable
$ mkdir -p ~/app/sentinel && cd ~/app/sentinel && echo '{ "type": "module" }' > package.json

$ printf '{ "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022", "noEmit": true, "skipLibCheck": true, "allowImportingTsExtensions": true } }\n' > tsconfig.json
```

The program increments a counter four times a second, 60 times, and prints the time and the count every fifth time. It also prints the topology events node-redis emits as it finds the Sentinels, the primary and its changes:

```console runnable
$ cat > counter.ts <<'EOF'
import { createSentinel } from 'redis'

const sentinel = createSentinel({
  name: 'mymaster',
  sentinelRootNodes: [
    { host: '127.0.0.1', port: 26379 },
    { host: '127.0.0.1', port: 26380 },
    { host: '127.0.0.1', port: 26381 },
  ],
})
sentinel.on('error', (err: Error) => console.log('error:', err.message))
sentinel.on('topology-change', (event) => {
  if ('node' in event) console.log('topology:', event.type, `${event.node.host}:${event.node.port}`)
})
await sentinel.connect()

const start = Date.now()
const seconds = () => ((Date.now() - start) / 1000).toFixed(1)
for (let i = 1; i <= 60; i++) {
  try {
    const n = await sentinel.incr('ticks')
    if (i % 5 === 0) console.log(`${seconds()}s ticks=${n}`)
  } catch (err) {
    console.log(`${seconds()}s failed: ${(err as Error).message}`)
  }
  await new Promise((resolve) => setTimeout(resolve, 250))
}
await sentinel.close()
EOF

$ tsc -p . && echo types ok
types ok
```

`name` and `sentinelRootNodes` are the two things a Sentinel client is configured with. The commands are the same as on a plain client: `sentinel.incr` sends `INCR` to the primary, wherever it is now.

Run it, and four seconds in, freeze the primary, 6380, for 12 seconds:

```console runnable
$ ( (sleep 4; redis-cli -p 6380 DEBUG SLEEP 12 > /dev/null) & ); node counter.ts
topology: SENTINEL_CHANGE 127.0.0.1:26379
topology: MASTER_CHANGE 127.0.0.1:6380
1.0s ticks=5
2.3s ticks=10
topology: MASTER_CHANGE 127.0.0.1:6381
15.5s ticks=15
16.8s ticks=20
18.1s ticks=25
19.3s ticks=30
20.6s ticks=35
21.9s ticks=40
23.1s ticks=45
24.4s ticks=50
25.7s ticks=55
26.9s ticks=60
```

Read it from the top. node-redis connected to the first Sentinel in its list, 26379, and asked it for the primary: 6380. Then the primary froze. The next `INCR` didn't fail: it waited, with no error, while the Sentinels saw the primary down and promoted 6381, and node-redis heard about it and sent the command again to the new primary. The `MASTER_CHANGE` event names the new primary, and the count went on from where it stopped: 60 increments, and the last answer is 60, so the new primary has every one of them exactly once. The gap in the times is the whole outage as the application saw it; how long it lasts depends on `down-after-milliseconds`, on the failover, and on when the client hears of it.

The command node-redis sent again had also reached the frozen 6380, and sat in its input buffer. When 6380 woke, it ran that `INCR` on its own copy, as a primary that no longer was one, until Sentinel turned it into a replica and its data was replaced with 6381's. A retried command can reach two servers; here the copy that lost was thrown away.

What node-redis did, in the terms of the specification:

- It subscribed on the Sentinel to its events, `+switch-master`, `+sdown`, `-odown` and others, and asks again for the primary when one arrives.
- A command that fails with `READONLY`, or on a connection that dropped, makes it ask the Sentinels again and retry the command, up to `maxCommandRediscovers` times (16 by default).
- A command sent while it is finding the primary waits for it, rather than failing.

The subscriber on 26381 heard the failover too:

```console runnable
$ cat ~/switches.txt
subscribe
+switch-master
1
message
+switch-master
mymaster 127.0.0.1 6380 127.0.0.1 6381
```

## More createSentinel options

- **`nodeClientOptions`** are passed to every connection to a Redis server, for example `{ password: 's3cret' }`, or a `username` with ACLs. **`sentinelClientOptions`** do the same for the connections to Sentinels, when they have a password of their own.
- **`masterPoolSize`** is the number of connections to the primary, 1 by default. **`replicaPoolSize`**, 0 by default, opens that many connections to each replica, and then node-redis sends read-only commands such as `GET` to the replicas. Those reads can be a little behind the primary.
- **`sentinel.acquire()`** leases one connection to the primary for a group of commands that must share a connection, such as `WATCH`, `MULTI` and `EXEC`. Call `release()` on it when done, in a `finally`.
- **`nodeAddressMap`** translates the addresses Sentinel gives into ones the client can reach, for Sentinels and servers behind NAT or in containers.

Stop the lab:

```console runnable
$ rlab stop

$ redis-cli REPLICAOF NO ONE
OK

$ redis-cli CONFIG REWRITE
OK
```

## Practice

```quiz
id: scl-config
question: What is a Sentinel client configured with?
options:
  - The primary's address, and the replicas' addresses for failover
  - text: A list of Sentinel addresses and the name of the primary
    correct: true
  - One Sentinel address
  - The primary's run ID
explain: The name is the one in `sentinel monitor`. The client asks the Sentinels for the address every time it needs one.
```

```quiz
id: scl-role
question: "A Sentinel answered `127.0.0.1 6379`. Why does a client still send ROLE to 6379 before using it?"
options:
  - To read the replication offset
  - text: A Sentinel cut off from the others can give an old primary. ROLE answering master confirms it; anything else means ask again
    correct: true
  - To authenticate
  - Because GET-MASTER-ADDR-BY-NAME may return a replica on purpose
explain: A Sentinel that just restarted answered from its old file for a moment, until the others' hellos updated it.
```

```quiz
id: scl-null
question: "The first Sentinel in a client's list refuses the connection. What does the specification say the client does?"
options:
  - Report an error to the application
  - Wait for it to restart
  - text: Try the next Sentinel, and move the one that answers to the front of the list
    correct: true
  - Connect to the last known primary
explain: An error goes to the application only when no Sentinel in the list answers.
```

```quiz
id: scl-kill
question: Why does Sentinel send CLIENT KILL TYPE normal and CLIENT KILL TYPE pubsub to a server whose role it changes?
options:
  - To free memory before the resync
  - text: To make every client of that server reconnect and ask Sentinel again, even clients that would not otherwise notice the change
    correct: true
  - To stop clients from reading stale data during the resync only
  - Because REPLICAOF needs no clients connected
explain: A client blocked in BLPOP, or a subscriber, would wait on the old server for ever.
```

```quiz
id: scl-readonly
question: "A client's write answers `READONLY You can't write against a read only replica`. What does it mean, and what should a Sentinel client do?"
options:
  - The key is read-only; skip the write
  - text: The server it's connected to was turned into a replica. Ask the Sentinels for the primary again and retry
    correct: true
  - The Sentinels are in TILT mode; wait
  - The primary is full; evict and retry
explain: node-redis does exactly this, up to maxCommandRediscovers times.
```

```quiz
id: scl-outage
question: "In the counter run, the INCRs during the 8-second outage neither failed nor counted twice. What did node-redis do with them?"
options:
  - text: It held each command until it found the new primary through the Sentinels, then sent it there
    correct: true
  - It buffered them in a local counter and sent the total later
  - It sent them to a replica
  - It dropped them and the counter skipped ahead
explain: The program waited on the await. An application with a deadline would set a timeout of its own.
```

```quiz
id: scl-replicas
question: "With `replicaPoolSize: 1`, what changes?"
options:
  - Writes go to replicas too
  - text: node-redis opens one connection to each replica and sends read-only commands to them, which may be slightly behind
    correct: true
  - It keeps one spare connection to the primary
  - It promotes a replica on errors
explain: The default, 0, sends everything to the primary.
```

```task
id: scl-task
title: Visits through Sentinel
goal: |
  Three Sentinels watch the primary `mymaster`, on 26379, 26380 and 26381. Write ~/app/sentinel/visits.ts: a program that increments the key `visits` once on the current primary, prints the new value alone on a line, and exits. It must find the primary through the Sentinels, so that it keeps working after a failover. `node visits.ts` runs it.
setup: |
  kill -CONT $(cat /var/lib/rlab/*/pid 2>/dev/null) 2>/dev/null
  rlab stop > /dev/null 2>&1
  redis-cli REPLICAOF NO ONE > /dev/null
  redis-cli CONFIG SET min-replicas-to-write 0 > /dev/null
  redis-cli CONFIG REWRITE > /dev/null
  rlab replicas 2 > /dev/null
  rlab sentinel 3 > /dev/null
  mkdir -p /home/learner/app/sentinel
  echo '{ "type": "module" }' > /home/learner/app/sentinel/package.json
  rm -f /home/learner/app/sentinel/visits.ts
  chown -R learner:learner /home/learner/app
hints:
  - "`createSentinel({ name: 'mymaster', sentinelRootNodes: [...] })` from 'redis', then `await sentinel.connect()`."
  - "`console.log(await sentinel.incr('visits'))`, then `await sentinel.close()` so the program exits."
checks:
  - name: it counts
    run: cd /home/learner/app/sentinel && a=$(node visits.ts) && b=$(node visits.ts) && [ "$b" -eq $((a + 1)) ] && echo counts
    expect: counts
  - name: it follows a failover
    run: |
      cd /home/learner/app/sentinel
      i=0; until [ "$(redis-cli -p 26380 SENTINEL MASTER mymaster | paste - - | awk '$1 == "flags" { print $2 }')" = master ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done
      old=$(redis-cli -p 26380 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | tail -1)
      redis-cli -p 26380 SENTINEL FAILOVER mymaster > /dev/null
      i=0; until [ "$(redis-cli -p 26380 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | tail -1)" != "$old" ] || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done
      new=$(redis-cli -p 26380 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | tail -1)
      n=$(node visits.ts)
      [ -n "$n" ] && [ "$new" != "$old" ] && [ "$n" = "$(redis-cli -p "$new" GET visits)" ] && echo follows
    expect: follows
solution: |
  cd ~/app/sentinel
  cat > visits.ts <<'EOF'
  import { createSentinel } from 'redis'

  const sentinel = createSentinel({
    name: 'mymaster',
    sentinelRootNodes: [
      { host: '127.0.0.1', port: 26379 },
      { host: '127.0.0.1', port: 26380 },
      { host: '127.0.0.1', port: 26381 },
    ],
  })
  await sentinel.connect()
  console.log(await sentinel.incr('visits'))
  await sentinel.close()
  EOF
```
