---
id: the-platform
title: The platform
summary: "Build the Redis an online shop runs on, from the pieces of this course: a primary with AOF, two replicas, min-replicas-to-write, three Sentinels, and an ACL user for the application with only the rights it needs, on every server, since users don't replicate. Then check each piece the way you'd check it in production."
minutes: 40
objectives:
  - Assemble a primary, replicas and Sentinels with AOF and min-replicas-to-write
  - Create the application's ACL user on every server, and explain why it must be on each
  - Check the platform with ROLE, INFO, SENTINEL and ACL DRYRUN before an application uses it
sources:
  - title: "High availability with Redis Sentinel"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/sentinel/
  - title: "Redis persistence"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/persistence/
  - title: "ACL"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/security/acl/
---

## What the shop needs

The capstone is an online shop's backend, built from what this course covered. The application, in the next lesson, uses Redis for search over the catalog, a page cache, sessions, a rate limiter, a job queue and a best-seller leaderboard. The last lesson fails the primary while orders come in. Its Redis must therefore:

- **keep its data**: AOF with `appendfsync everysec`, as the [[aof]] and [[persistence-strategy]] modules chose for data that matters.
- **survive a failed primary**: two replicas and three Sentinels, as in the [[sentinel]] module, so a majority can agree and promote a replica.
- **refuse writes it can't replicate**: `min-replicas-to-write 1`, from the [[replication-guarantees]] module, so a primary cut off from both replicas stops accepting writes it would lose.
- **give the application only what it needs**: an ACL user limited to the `shop:` keys and the commands it uses, from the [[security-and-acls]] module.

Everything runs on this machine, on the course's server, port 6379, and `rlab`'s ports, as the Sentinel modules did. In production, each server and each Sentinel gets a machine of its own.

## The platform as a script

A platform you build by hand once, you'll build again: after a test, on a new machine, or in the next two lessons. Write it as a script:

```console runnable
$ cat > ~/platform.sh <<'EOF'
#!/bin/sh
# the shop's Redis: a primary on 6379 with AOF, two replicas, three Sentinels,
# and the application's user on every server
rlab stop > /dev/null 2>&1
redis-cli REPLICAOF NO ONE > /dev/null
redis-cli CONFIG SET min-replicas-to-write 0 > /dev/null
redis-cli FLUSHALL > /dev/null
redis-cli CONFIG SET appendonly yes appendfsync everysec min-replicas-to-write 1 min-replicas-max-lag 10 > /dev/null
rlab replicas 2
for p in 6379 6380 6381; do
  redis-cli -p $p CONFIG SET appendonly yes min-replicas-to-write 1 min-replicas-max-lag 10 > /dev/null
  redis-cli -p $p ACL SETUSER shop reset on '>shop-Pw-2026' '~shop:*' resetchannels \
    +@read +@write +@search +@connection -@dangerous +role +wait > /dev/null
done
rlab sentinel 3
EOF

$ sh ~/platform.sh
replica 6380
replica 6381
sentinel 26379
sentinel 26380
sentinel 26381
```

Line by line:

- It starts from nothing: `rlab stop` ends earlier replicas and Sentinels, `REPLICAOF NO ONE` makes 6379 a primary again if a failover left it a replica, and `FLUSHALL` empties it. `min-replicas-to-write` goes to 0 first: left at 1 from an earlier run, with the replicas just stopped, it would make the primary refuse the `FLUSHALL`. That makes the script safe to run twice.
- AOF, and `min-replicas-to-write 1` with `min-replicas-max-lag 10`, go on the primary, then on every server: a replica that Sentinel promotes must behave like the primary it replaces. `CONFIG SET` only changes running servers; in production, the same lines go in each server's config file.
- `rlab replicas 2` starts 6380 and 6381 as replicas of 6379, and waits for their links.
- The ACL user `shop` is created on **every** server. ACL users are not replicated: each server keeps its own. A user made only on the primary would vanish for the application at the first failover, when a replica that never heard of it becomes the primary.
- `rlab sentinel 3` starts three Sentinels on 26379 to 26381, watching 6379 as `mymaster`, with a quorum of 2.

## Checking it

Check each piece the way you would before letting an application on:

```console runnable
$ redis-cli ROLE | head -1; redis-cli INFO replication | grep -E '^connected_slaves|^slave[0-9]'
master
connected_slaves:2
slave0:ip=127.0.0.1,port=6380,state=online,offset=14,lag=1,io-thread=0
slave1:ip=127.0.0.1,port=6381,state=online,offset=14,lag=0,io-thread=0

$ for p in 6379 6380 6381; do echo "$p $(redis-cli -p $p ROLE | head -1) aof=$(redis-cli -p $p CONFIG GET appendonly | tail -1) min-replicas=$(redis-cli -p $p CONFIG GET min-replicas-to-write | tail -1)"; done
6379 master aof=yes min-replicas=1
6380 slave aof=yes min-replicas=1
6381 slave aof=yes min-replicas=1

$ redis-cli -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster
1) "127.0.0.1"
2) "6379"

$ redis-cli -p 26379 SENTINEL CKQUORUM mymaster
OK 3 usable Sentinels. Quorum and failover authorization can be reached

$ for p in 6379 6380 6381; do echo "$p $(redis-cli -p $p ACL LIST | grep -c '^user shop')"; done
6379 1
6380 1
6381 1
```

The primary has two replicas, online; every server has AOF on and the same `min-replicas-to-write`; Sentinel names 6379 as the primary, and `CKQUORUM` confirms that the three Sentinels can reach a quorum and the majority a failover needs. The `shop` user exists on all three servers.

Then the user's rights, with `ACL DRYRUN`: what the application needs must pass, and what it doesn't must be refused:

```console runnable
$ set -f; for c in 'GET shop:cache:page:1' 'XADD shop:jobs * type receipt' 'FT.SEARCH shop:idx desk' 'WAIT 1 100' 'GET other:key' 'FLUSHALL' 'CONFIG SET maxmemory 1mb' 'KEYS *'; do echo "$c => $(redis-cli ACL DRYRUN shop $c)"; done; set +f
GET shop:cache:page:1 => OK
XADD shop:jobs * type receipt => OK
FT.SEARCH shop:idx desk => OK
WAIT 1 100 => OK
GET other:key => User shop has no permissions to access the 'other:key' key
FLUSHALL => User shop has no permissions to run the 'flushall' command
CONFIG SET maxmemory 1mb => User shop has no permissions to run the 'config|set' command
KEYS * => User shop has no permissions to run the 'keys' command
```

`+@connection -@dangerous` gives the commands a client library sends as it connects, such as `HELLO` and `CLIENT SETINFO`, without the dangerous ones like `CLIENT KILL`. `+role` lets the Sentinel client confirm it reached the primary, and `+wait` lets the application wait for replicas, which the last lesson needs. `FLUSHALL`, `CONFIG` and `KEYS` are refused, and so are keys outside `shop:`. `set -f` keeps the shell from expanding the `*` in two of the commands into file names.

One thing this lab leaves out: the `default` user still has no password, since the replicas and Sentinels use it. In production, give `default` a password, or switch it off, and give replicas `masteruser` and `masterauth` and Sentinels `auth-user` and `auth-pass`, so every connection authenticates.

## Putting the course's server back

The capstone changes the course's server on 6379. Every lesson of this module ends by putting it back as it was, the settings first: with `min-replicas-to-write 1` and its replicas stopped, the primary would refuse `FLUSHALL` with `NOREPLICAS Not enough good replicas to write`, the guarantee doing its job:

```console runnable
$ rlab stop

$ redis-cli REPLICAOF NO ONE; redis-cli CONFIG SET appendonly no min-replicas-to-write 0
OK
OK

$ redis-cli FLUSHALL; redis-cli ACL DELUSER shop
OK
(integer) 1

$ redis-cli CONFIG REWRITE
OK
```

```quiz
id: cp-acl-replicate
question: "Why must the application's ACL user be created on every server, not only on the primary?"
options:
  - text: "ACL users aren't replicated, so a promoted replica wouldn't know the user, and the application couldn't log in after a failover"
    correct: true
  - "Replicas refuse unauthenticated replication"
  - "Sentinel requires it"
  - "It doesn't need to be"
explain: "Each server keeps its own ACLs, in its config file or ACL file."
```

```quiz
id: cp-same-config
question: "Why set AOF and min-replicas-to-write on the replicas too?"
options:
  - text: "A replica that Sentinel promotes must keep the guarantees of the primary it replaces"
    correct: true
  - "Replicas can't replicate without AOF"
  - "Sentinel copies settings between servers"
  - "To make replicas faster"
explain: "Sentinel changes roles, not settings."
```

```quiz
id: cp-min-replicas
question: "What does min-replicas-to-write 1 protect the shop from?"
options:
  - text: "A primary cut off from both replicas accepting writes that a failover would then lose"
    correct: true
  - "Too many clients"
  - "Slow replicas"
  - "Disk failures"
explain: "After min-replicas-max-lag seconds without a replica's acknowledgement, it refuses writes."
```

```quiz
id: cp-ckquorum
question: "What does SENTINEL CKQUORUM mymaster confirm?"
options:
  - text: "That enough Sentinels are reachable to reach the quorum and to authorize a failover"
    correct: true
  - "That the replicas are in sync"
  - "That the primary has AOF on"
  - "That the ACL users match"
explain: "Run it after any change to the Sentinels."
```

```quiz
id: cp-connection
question: "Why does the shop user get +@connection -@dangerous?"
options:
  - text: "Client libraries send connection commands such as HELLO and CLIENT SETINFO, and the dangerous ones, like CLIENT KILL, are taken away again"
    correct: true
  - "To allow FLUSHALL"
  - "To manage Sentinels"
  - "For replication"
explain: "Rules apply left to right."
```

```task
id: cp-build
title: Build the platform
goal: |
  Build the shop's platform on this machine: the server on 6379 as primary with AOF on and `min-replicas-to-write 1`, two replicas on 6380 and 6381 with the same settings, three Sentinels on 26379 to 26381 watching it as `mymaster`, and on every server a user `shop`, with the password `shop-Pw-2026`, limited to keys starting with `shop:`. Writing `~/platform.sh` as in the lesson and running it is one way.
setup: |
  rlab stop > /dev/null 2>&1
  redis-cli REPLICAOF NO ONE > /dev/null
  redis-cli CONFIG SET appendonly no min-replicas-to-write 0 > /dev/null
  redis-cli FLUSHALL > /dev/null
  redis-cli ACL DELUSER shop > /dev/null
  redis-cli CONFIG REWRITE > /dev/null
  rm -f /home/learner/platform.sh
hints:
  - "`CONFIG SET appendonly yes min-replicas-to-write 1` on each server, `rlab replicas 2`, `rlab sentinel 3`."
  - "`ACL SETUSER shop on '>shop-Pw-2026' '~shop:*' ...` on 6379, 6380 and 6381."
checks:
  - name: Sentinel sees the primary and two replicas
    run: "echo \"$(redis-cli -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | tail -1) $(redis-cli -p 26379 SENTINEL REPLICAS mymaster | grep -c -x name)\""
    expect: 6379 2
    within: 15
  - name: every server has AOF, min-replicas and the user
    run: "for p in 6379 6380 6381; do echo \"$(redis-cli -p $p CONFIG GET appendonly | tail -1) $(redis-cli -p $p CONFIG GET min-replicas-to-write | tail -1) $(redis-cli -p $p ACL DRYRUN shop GET shop:x) $(redis-cli -p $p AUTH shop shop-Pw-2026)\"; done | sort -u"
    expect: yes 1 OK OK
solution: |
  cat > ~/platform.sh <<'EOF'
  #!/bin/sh
  rlab stop > /dev/null 2>&1
  redis-cli REPLICAOF NO ONE > /dev/null
  redis-cli CONFIG SET min-replicas-to-write 0 > /dev/null
  redis-cli FLUSHALL > /dev/null
  redis-cli CONFIG SET appendonly yes appendfsync everysec min-replicas-to-write 1 min-replicas-max-lag 10 > /dev/null
  rlab replicas 2
  for p in 6379 6380 6381; do
    redis-cli -p $p CONFIG SET appendonly yes min-replicas-to-write 1 min-replicas-max-lag 10 > /dev/null
    redis-cli -p $p ACL SETUSER shop reset on '>shop-Pw-2026' '~shop:*' resetchannels +@read +@write +@search +@connection -@dangerous +role +wait > /dev/null
  done
  rlab sentinel 3
  EOF
  sh ~/platform.sh
```
