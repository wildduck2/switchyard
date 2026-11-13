---
id: sentinel-commands
title: The SENTINEL commands
summary: "Talk to a Sentinel with redis-cli: the few commands it accepts, everything SENTINEL MASTER, REPLICAS and SENTINELS report, a forced failover with SENTINEL FAILOVER and the events it publishes, runtime changes with SENTINEL SET and SENTINEL CONFIG, adding and removing primaries, replicas and Sentinels, passwords, and TILT mode."
minutes: 50
objectives:
  - Read a Sentinel's view of a primary, its replicas and the other Sentinels, field by field
  - Force a failover with SENTINEL FAILOVER, steer it with replica-priority, and follow it through the Pub/Sub events
  - Change a monitored primary's settings at runtime on every Sentinel, and add or remove primaries, replicas and Sentinels
  - Configure Sentinel for servers with a password, and say what TILT mode protects against
sources:
  - title: "High availability with Redis Sentinel"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/sentinel/
---

## A clean start

Start from a clean lab. If the last lesson's task left a Sentinel or a replica running, `rlab stop` stops it, and the lab server goes back to being a primary with nothing Sentinel wrote in its configuration file:

```console runnable
$ rlab stop

$ redis-cli REPLICAOF NO ONE
OK

$ redis-cli CONFIG REWRITE
OK
```

Then a primary, two replicas and three Sentinels, as before:

```console runnable
$ rlab replicas 2
replica 6380
replica 6381

$ rlab sentinel 3
sentinel 26379
sentinel 26380
sentinel 26381
```

## What a Sentinel answers

A Sentinel speaks the same protocol as a Redis server, so `redis-cli -p 26379` talks to it. But it holds no data, and it accepts only a short list of commands:

```console runnable
$ redis-cli -p 26379 COMMAND LIST | grep -v '|' | sort | paste -sd ' '
acl auth client command hello info ping psubscribe publish punsubscribe role sentinel shutdown subscribe unsubscribe

$ redis-cli -p 26379 SET greeting hello
(error) ERR unknown command 'SET', with args beginning with: 'greeting' 'hello' 

$ redis-cli -p 26379 ROLE
1) "sentinel"
2) 1) "mymaster"
```

`ROLE` on a Sentinel answers `sentinel` and the names of the primaries it monitors. Everything else goes through one command, `SENTINEL`, with a subcommand. Even configuration: `CONFIG` is missing from the list, and `SENTINEL CONFIG` and `SENTINEL SET` take its place.

## The primary

`SENTINEL MASTERS` lists every monitored primary, and `SENTINEL MASTER name` shows one. The answer is a flat list of field names and values; `paste - -` puts each pair on a line:

```console runnable
$ redis-cli -p 26379 SENTINEL MASTER mymaster | paste - -
name	mymaster
ip	127.0.0.1
port	6379
runid	2049a949d36b41af6c532e540f733b807812c9d3
flags	master
link-pending-commands	0
link-refcount	1
last-ping-sent	0
last-ok-ping-reply	1059
last-ping-reply	1059
down-after-milliseconds	5000
info-refresh	2134
role-reported	master
role-reported-time	2143
config-epoch	0
num-slaves	2
num-other-sentinels	2
quorum	2
failover-timeout	10000
parallel-syncs	1
```

The fields that matter most:

- **`flags`**: `master` while all is well. Trouble adds to it: `s_down` and `o_down` for the two kinds of down, `disconnected` when the Sentinel has no link to the server, `failover_in_progress` during a failover.
- **`last-ok-ping-reply`**: milliseconds since the last valid answer to `PING`. When it passes `down-after-milliseconds`, the flags get `s_down`. `last-ping-sent` is 0 when no `PING` is waiting for its answer.
- **`info-refresh`**: milliseconds since the last `INFO` from the server, which Sentinel sends every 10 seconds (every second during a failover).
- **`role-reported`**: what the server's own `INFO` says it is. A primary that reports `slave` is one Sentinel will deal with.
- **`config-epoch`**: the epoch of the failover that made this the primary; 0 means no failover yet.
- **`num-slaves`** and **`num-other-sentinels`**: what discovery found.
- **`quorum`**, **`down-after-milliseconds`**, **`failover-timeout`** and **`parallel-syncs`**: the settings from the configuration file.

## Replicas and Sentinels

`SENTINEL REPLICAS` lists the replicas, with the same kind of fields and a few of their own. `SENTINEL SLAVES` is its old name. The first replica:

```console runnable
$ redis-cli -p 26379 SENTINEL REPLICAS mymaster | paste - - | head -21
name	127.0.0.1:6381
ip	127.0.0.1
port	6381
runid	a3f3ad69f8e68a2fed19aa6bdb3f7cd0d6fc0250
flags	slave
link-pending-commands	0
link-refcount	1
last-ping-sent	0
last-ok-ping-reply	1063
last-ping-reply	1063
down-after-milliseconds	5000
info-refresh	2081
role-reported	slave
role-reported-time	2139
master-link-down-time	0
master-link-status	ok
master-host	127.0.0.1
master-port	6379
slave-priority	100
slave-repl-offset	14
replica-announced	1
```

These are the fields replica selection reads. `master-link-down-time` is how long the replica has been cut off from its primary; a replica cut off too long is never promoted, since its data is too old. `slave-priority` is its `replica-priority`, and `slave-repl-offset` is how much of the primary's stream it has processed. `replica-announced` is 1 unless the replica sets `replica-announced no`; such a replica is left out of `SENTINEL REPLICAS`, so clients never hear of it, but it can still be promoted.

`SENTINEL SENTINELS` lists the other Sentinels, without the one you asked. Their `name` is their ID, and two fields belong to elections: `voted-leader` is the Sentinel this one last voted for, `?` if none, and `voted-leader-epoch` the epoch of that vote:

```console runnable
$ redis-cli -p 26379 SENTINEL SENTINELS mymaster | paste - - | awk '$1 ~ /^(name|port|flags|last-hello-message|voted-leader|voted-leader-epoch)$/'
name	75a8a3bebdd37a79479033a56bdaff75041356a4
port	26380
flags	sentinel
last-hello-message	86
voted-leader	?
voted-leader-epoch	0
name	fbe9271f18fc97eb58b282e5ebe6eb5df058b8ed
port	26381
flags	sentinel,disconnected
last-hello-message	88
voted-leader	?
voted-leader-epoch	0
```

`last-hello-message` is milliseconds since that Sentinel's last hello. A Sentinel whose hellos stop is marked `s_down` like any server. Right after start-up, a Sentinel can show another as `disconnected` for a moment: it has heard that Sentinel's hellos, but hasn't yet opened its own connection to it.

## The short answers

```console runnable
$ redis-cli -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster
1) "127.0.0.1"
2) "6379"

$ redis-cli -p 26379 SENTINEL MYID
"4bf537ee9c8d77b6c0b1e61121445dcbc0e2b3bc"

$ redis-cli -p 26379 SENTINEL CKQUORUM mymaster
OK 3 usable Sentinels. Quorum and failover authorization can be reached
```

`GET-MASTER-ADDR-BY-NAME` is what clients ask. `MYID` is the Sentinel's ID, the one in its `sentinel myid` line. `CKQUORUM` counts the Sentinels this one can reach, and checks them against the quorum and against the majority a failover needs.

A few more show what Sentinel uses inside. `SENTINEL INFO-CACHE` returns the last `INFO` output it got from the primary and from each replica, each with its age in milliseconds: here the primary's was 2156 ms old, and the text after the number is that `INFO`. `SENTINEL IS-MASTER-DOWN-BY-ADDR` is the question Sentinels ask each other: with a run ID of `*` it only asks whether this Sentinel sees the primary down (0 means no), and with a real run ID it also asks for a vote. `SENTINEL DEBUG` lists Sentinel's internal timers, in milliseconds, and can change them for testing:

```console runnable
$ redis-cli -p 26379 SENTINEL INFO-CACHE mymaster | head -5
mymaster
2156
# Server
redis_version:8.10.3
redis_git_sha1:00000000

$ redis-cli -p 26379 SENTINEL IS-MASTER-DOWN-BY-ADDR 127.0.0.1 6379 0 '*'
1) (integer) 0
2) "*"
3) (integer) 0

$ redis-cli -p 26379 SENTINEL DEBUG | paste - -
INFO-PERIOD	10000
PING-PERIOD	1000
ASK-PERIOD	1000
PUBLISH-PERIOD	2000
DEFAULT-DOWN-AFTER	30000
DEFAULT-FAILOVER-TIMEOUT	180000
TILT-TRIGGER	2000
TILT-PERIOD	30000
SLAVE-RECONF-TIMEOUT	10000
MIN-LINK-RECONNECT-PERIOD	15000
ELECTION-TIMEOUT	10000
SCRIPT-MAX-RUNTIME	60000
SCRIPT-RETRY-DELAY	30000
```

The timers are the numbers the last lesson described: `INFO` every 10 seconds, `PING` every second, a hello every 2 seconds, and the defaults of 30 seconds for `down-after-milliseconds` and 3 minutes for `failover-timeout`.

## A forced failover, and its events

Every step of a failover is also published as a Pub/Sub message on the Sentinel, on a channel named after the event. Subscribe to all of them in the background, writing to a file:

```console runnable
$ (redis-cli -p 26379 PSUBSCRIBE '*' < /dev/null > ~/events.txt 2>&1 &)
```

`SENTINEL FAILOVER` starts a failover now, with the primary up, and without asking the other Sentinels: no ODOWN, no election. It's for planned work, such as moving the primary off a machine you are about to restart. Sentinel picks the replica as in an automatic failover, and `replica-priority 0` keeps a replica out of the choice for good. Make 6381 the only candidate, and fail over:

```console runnable
$ redis-cli -p 6380 CONFIG SET replica-priority 0
OK

$ redis-cli -p 26379 SENTINEL FAILOVER mymaster
OK

$ redis-cli -p 26379 SENTINEL FAILOVER mymaster
(error) INPROG Failover already in progress
```

A second failover can't start while one is running. Wait for the switch, and for the old primary to be turned into a replica:

```console runnable
$ i=0; until [ "$(redis-cli -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | tail -1)" = 6381 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster
1) "127.0.0.1"
2) "6381"

$ i=0; until [ "$(redis-cli ROLE | head -1)" = slave ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done; redis-cli ROLE | head -3
slave
127.0.0.1
6381
```

The event file has four lines per message: `pmessage`, the pattern, the channel and the payload. Skip the three lines of the subscription's own answer, and print the channel and the payload:

```console runnable
$ tail -n +4 ~/events.txt | paste - - - - | cut -f 3,4
+new-epoch	1
+try-failover	master mymaster 127.0.0.1 6379
+vote-for-leader	4bf537ee9c8d77b6c0b1e61121445dcbc0e2b3bc 1
+elected-leader	master mymaster 127.0.0.1 6379
+failover-state-select-slave	master mymaster 127.0.0.1 6379
+selected-slave	slave 127.0.0.1:6381 127.0.0.1 6381 @ mymaster 127.0.0.1 6379
+failover-state-send-slaveof-noone	slave 127.0.0.1:6381 127.0.0.1 6381 @ mymaster 127.0.0.1 6379
+failover-state-wait-promotion	slave 127.0.0.1:6381 127.0.0.1 6381 @ mymaster 127.0.0.1 6379
-role-change	slave 127.0.0.1:6381 127.0.0.1 6381 @ mymaster 127.0.0.1 6379 new reported role is master
+promoted-slave	slave 127.0.0.1:6381 127.0.0.1 6381 @ mymaster 127.0.0.1 6379
+failover-state-reconf-slaves	master mymaster 127.0.0.1 6379
+slave-reconf-sent	slave 127.0.0.1:6380 127.0.0.1 6380 @ mymaster 127.0.0.1 6379
+slave-reconf-inprog	slave 127.0.0.1:6380 127.0.0.1 6380 @ mymaster 127.0.0.1 6379
+slave-reconf-done	slave 127.0.0.1:6380 127.0.0.1 6380 @ mymaster 127.0.0.1 6379
+failover-end	master mymaster 127.0.0.1 6379
+switch-master	mymaster 127.0.0.1 6379 127.0.0.1 6381
+slave	slave 127.0.0.1:6380 127.0.0.1 6380 @ mymaster 127.0.0.1 6381
+slave	slave 127.0.0.1:6379 127.0.0.1 6379 @ mymaster 127.0.0.1 6381
-role-change	slave 127.0.0.1:6379 127.0.0.1 6379 @ mymaster 127.0.0.1 6381 new reported role is master
```

The same steps as the automatic failover, without `+sdown` and `+odown`, and with only this Sentinel's own vote: it still opens a new epoch, so the others will take its result as the newest configuration. The payload names the instance: its type, its name, address and port, and after `@` the primary it belongs to. A plus sign mostly marks something starting or appearing, and a minus sign something ending.

**`-role-change`** is a server reporting a role other than the one Sentinel expects: 6381 saying `master` while still listed as a replica during its promotion, and then 6379 saying `master` after the switch. One of the Sentinels turned 6379 into a replica with `+convert-to-slave`. It wasn't 26379 this time, so that event went out on another Sentinel and isn't in this file; `+role-change` follows once the server reports the role Sentinel wants.

A few more events show up only in other situations:

- **`-sdown`** and **`-odown`**: a server answers again.
- **`+reset-master`**: someone ran `SENTINEL RESET`.
- **`+failover-detected`**: a failover done by someone else, a person or another Sentinel, seen when a replica reports it's a primary.
- **`-dup-sentinel`**: an old entry for a restarted Sentinel was removed.
- **`-failover-abort-not-elected`**, **`-failover-abort-no-good-slave`** and **`+failover-end-for-timeout`**: failovers that didn't happen or didn't finish.
- **`+tilt`** and **`-tilt`**: TILT mode, at the end of this lesson.

Subscribe to `+switch-master` alone to learn about new primaries; the next lesson does that in a client. The subscriber ends when its Sentinel stops.

## Changing a Sentinel at runtime

`SENTINEL SET` changes a monitored primary's settings, and Sentinel saves them to its file at once:

```console runnable
$ redis-cli -p 26379 SENTINEL SET mymaster down-after-milliseconds 3000 parallel-syncs 2
OK

$ grep -E 'down-after|parallel-syncs' /var/lib/rlab/26379/sentinel.conf
sentinel down-after-milliseconds mymaster 3000
sentinel parallel-syncs mymaster 2

$ redis-cli -p 26380 SENTINEL MASTER mymaster | paste - - | grep -E '^(down-after-milliseconds|parallel-syncs)\s'
down-after-milliseconds	5000
parallel-syncs	1
```

It changed only the Sentinel it was sent to: 26380 still has the old values. Sentinels share the primary's address, not its settings, so a change must be made on every Sentinel:

```console runnable
$ for p in 26380 26381; do redis-cli -p $p SENTINEL SET mymaster down-after-milliseconds 3000 parallel-syncs 2; done
OK
OK
```

The quorum is a setting too. Raise it past the number of Sentinels, and `CKQUORUM` says a failover can no longer happen:

```console runnable
$ redis-cli -p 26379 SENTINEL SET mymaster quorum 4
OK

$ redis-cli -p 26379 SENTINEL CKQUORUM mymaster
(error) NOQUORUM 3 usable Sentinels. Not enough available Sentinels to reach the specified quorum for this master

$ redis-cli -p 26379 SENTINEL SET mymaster quorum 2
OK
```

`SENTINEL SET` refuses the two settings that run programs, `notification-script` and `client-reconfig-script`. They can only be set in the file, unless the file sets `sentinel deny-scripts-reconfig no`, so that someone who can reach Sentinel's port can't make it run a program of their choice:

```console runnable
$ redis-cli -p 26379 SENTINEL SET mymaster notification-script /bin/true
(error) ERR Reconfiguration of scripts path is denied for security reasons. Check the deny-scripts-reconfig configuration directive in your Sentinel configuration
```

A notification script runs for every warning-level event, with the event and its payload as arguments; a client reconfiguration script runs after every failover with the old and the new address, so it can update a proxy or a DNS record. `SENTINEL PENDING-SCRIPTS` lists the ones waiting to run.

Settings that aren't about one primary are global, and `SENTINEL CONFIG GET` and `SENTINEL CONFIG SET` handle them:

```console runnable
$ redis-cli -p 26379 SENTINEL CONFIG GET '*' | paste - -
resolve-hostnames	no
announce-hostnames	no
announce-ip	
announce-port	0
sentinel-user	
sentinel-pass	
loglevel	notice
```

`announce-ip` and `announce-port` are the address a Sentinel gives in its hello messages, for a Sentinel behind NAT or in a container whose own address others can't reach. `resolve-hostnames` and `announce-hostnames` let Sentinel work with host names instead of IP addresses. `sentinel-user` and `sentinel-pass` are below, with passwords.

`SENTINEL FLUSHCONFIG` rewrites the file from the Sentinel's state, for a file someone edited by mistake.

## Adding and removing

`SENTINEL MONITOR` adds a primary at runtime, with the same arguments as the `sentinel monitor` line, and `SENTINEL REMOVE` drops one:

```console runnable
$ rlab server 6390
server 6390

$ redis-cli -p 26379 SENTINEL MONITOR side 127.0.0.1 6390 1
OK

$ redis-cli -p 26379 SENTINEL MASTERS | grep -A1 -x name
name
side
--
name
mymaster

$ redis-cli -p 26379 SENTINEL REMOVE side
OK

$ redis-cli -p 26379 SENTINEL REMOVE side
(error) ERR No such master with that name
```

`SENTINEL MONITOR` on one Sentinel makes one Sentinel watch it: as with `SENTINEL SET`, run it on each.

Sentinel never forgets a replica or a Sentinel on its own. A replica that goes away for good stays in the list, flagged `s_down`, so that Sentinel can take it back if it returns. To remove it, stop it and then send `SENTINEL RESET` to every Sentinel. `RESET` takes a pattern of primary names, clears the replicas and Sentinels it knows for each match, and finds the live ones again:

```console runnable
$ kill $(cat /var/lib/rlab/6380/pid)

$ i=0; until redis-cli -p 26379 SENTINEL REPLICAS mymaster | grep -q s_down || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 26379 SENTINEL REPLICAS mymaster | paste - - | awk '$1 == "name" || $1 == "flags"'
name	127.0.0.1:6379
flags	slave
name	127.0.0.1:6380
flags	s_down,slave,disconnected

$ for p in 26379 26380 26381; do redis-cli -p $p SENTINEL RESET mymaster; done
(integer) 1
(integer) 1
(integer) 1

$ i=0; until [ "$(redis-cli -p 26379 SENTINEL MASTER mymaster | paste - - | awk '$1 == "num-slaves" { print $2 }')" = 1 ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 26379 SENTINEL REPLICAS mymaster | paste - - | awk '$1 == "name"'
name	127.0.0.1:6379
```

`RESET` answered 1, the number of primaries that matched. The dead replica is gone, and the live one came back from the primary's next `INFO`.

The same goes for Sentinels. Adding one needs nothing but starting it: the others find it through the hello channel. The documentation's advice is to add them one at a time, 30 seconds apart, so that a partition in the middle doesn't leave two groups that each look like a majority. Removing one is like removing a replica: stop it, then `SENTINEL RESET *` on each of the others, 30 seconds apart, and check that `num-other-sentinels` is right on every one.

## Passwords

When the servers require a password, Sentinel needs it too, to send `PING`, `INFO` and `REPLICAOF`. It's set per primary, with `auth-pass`, and `auth-user` for an ACL user:

```console runnable
$ for p in 26379 26380 26381; do redis-cli -p $p SENTINEL SET mymaster auth-pass s3cret; done
OK
OK
OK

$ grep auth-pass /var/lib/rlab/26379/sentinel.conf
sentinel auth-pass mymaster s3cret

$ redis-cli -p 26379 SENTINEL MASTER mymaster | paste - - | grep -c auth
0
```

Saved in the file, and never shown by `SENTINEL MASTER`. Since any replica may become the primary, every server needs the same `requirepass`, and also a `masterauth` with it, so that a server turned into a replica can sync from the new primary.

With ACLs, Sentinel can use a user that may run only what it needs. The documentation's minimal user for Sentinel:

```
ACL SETUSER sentinel-user ON >somepassword allchannels +multi +slaveof +ping +exec +subscribe +config|rewrite +role +publish +info +client|setname +client|kill +script|kill
```

A Sentinel can have a password of its own as well. `requirepass` in `sentinel.conf` makes clients authenticate to it, and then the Sentinels need `sentinel sentinel-user` and `sentinel sentinel-pass` to authenticate to each other, all with the same values.

## TILT mode

Sentinel's decisions are about time: no answer for 5 seconds, a failover that takes too long. Its clock must be right. Sentinel runs a timer about ten times a second, and when two runs are more than 2 seconds apart (`TILT-TRIGGER`), or the clock goes backwards, it can't trust what it measured. The machine was frozen, overloaded, or someone set the clock.

It enters **TILT mode**: it keeps watching, but takes no action, no failovers and no votes, until 30 seconds (`TILT-PERIOD`) pass with the timer behaving. `INFO sentinel` shows it as `sentinel_tilt:1`, with the time spent in `sentinel_tilt_since_seconds`, and the `+tilt` and `-tilt` events announce it.

Last, `SENTINEL SIMULATE-FAILURE` makes a Sentinel crash at a chosen point of a failover, `crash-after-election` or `crash-after-promotion`, to test that the others finish the job. The next module uses it.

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
id: sc-commands
question: "`redis-cli -p 26379 SET k v` against a Sentinel answers `ERR unknown command`. Why?"
options:
  - The Sentinel needs a password
  - text: A Sentinel holds no data and accepts only a short list of commands, mostly SENTINEL subcommands
    correct: true
  - SET must be sent with the SENTINEL prefix
  - The Sentinel is in TILT mode
explain: Data commands go to the primary, whose address Sentinel gives you.
```

```quiz
id: sc-flags
question: "`SENTINEL MASTER mymaster` shows `flags s_down,master`. What does it mean?"
options:
  - text: This Sentinel hasn't had a valid answer from the primary for down-after-milliseconds; not yet enough Sentinels agree
    correct: true
  - The primary is down and a failover is running
  - The primary has no replicas
  - The primary was removed
explain: "o_down would show that quorum Sentinels agree; failover_in_progress that the failover started."
```

```quiz
id: sc-set-scope
question: "You run `SENTINEL SET mymaster down-after-milliseconds 3000` on one of three Sentinels. What do the other two use?"
options:
  - 3000, since Sentinels share their settings in hello messages
  - text: Their own value. SENTINEL SET changes only the Sentinel it is sent to, so run it on each
    correct: true
  - 3000 after the next failover
  - The default, 30000
explain: Sentinels spread the primary's address with its configuration epoch, not the settings.
```

```quiz
id: sc-failover
question: How is `SENTINEL FAILOVER mymaster` different from an automatic failover?
options:
  - It promotes a random replica
  - text: It starts at once, with the primary up, without ODOWN or a vote of the other Sentinels
    correct: true
  - It needs the primary to be down
  - It only changes the address clients get, not the servers' roles
explain: It's for planned changes. The other Sentinels learn the new primary from its newer configuration epoch.
```

```quiz
id: sc-priority
question: "A replica in a data centre far from the clients must never be promoted. What do you set?"
options:
  - "`replica-priority 100` on it"
  - text: "`replica-priority 0` on it"
    correct: true
  - "`parallel-syncs 0`"
  - "`replica-read-only yes`"
explain: Priority 0 takes a replica out of the choice. It still replicates and serves reads.
```

```quiz
id: sc-reset
question: "A replica was decommissioned for good, but `SENTINEL REPLICAS` still lists it with `s_down`. How do you remove it?"
options:
  - "`SENTINEL REMOVE` with its address"
  - text: "`SENTINEL RESET mymaster` on every Sentinel, after it's stopped"
    correct: true
  - Wait for failover-timeout
  - Delete its line from the primary's configuration
explain: Sentinel keeps replicas it has seen, in case they come back. RESET forgets them, and the live ones are found again from the primary.
```

```quiz
id: sc-auth
question: "The servers now require a password. What must the Sentinels have?"
options:
  - text: "`auth-pass` for the primary (and `auth-user` with ACLs), on every Sentinel; and every server needs masterauth to sync after a failover"
    correct: true
  - requirepass in sentinel.conf
  - Nothing; Sentinel is trusted by the servers
  - sentinel-pass only
explain: requirepass in sentinel.conf protects the Sentinel itself; sentinel-user and sentinel-pass are for Sentinels talking to each other.
```

```quiz
id: sc-tilt
question: "INFO sentinel shows `sentinel_tilt:1`. What is the Sentinel doing?"
options:
  - Failing over every primary
  - text: Watching but not acting, because its timer ran more than 2 seconds late or the clock went back. It leaves TILT after 30 seconds of normal timing
    correct: true
  - Refusing client connections
  - Waiting for a vote
explain: A frozen or overloaded machine makes every time-based decision suspect, so Sentinel stops deciding for a while.
```

```task
id: sc-task
title: Promote 6381, and only 6381
goal: |
  The lab server on 6379 has replicas on 6380 and 6381, and three Sentinels watch it as `mymaster`. Use Sentinel to make 6381 the primary while 6379 is up. Make sure Sentinel can't pick 6380.
setup: |
  kill -CONT $(cat /var/lib/rlab/*/pid 2>/dev/null) 2>/dev/null
  rlab stop > /dev/null 2>&1
  redis-cli REPLICAOF NO ONE > /dev/null
  redis-cli CONFIG SET min-replicas-to-write 0 > /dev/null
  redis-cli CONFIG REWRITE > /dev/null
  rlab replicas 2 > /dev/null
  rlab sentinel 3 > /dev/null
hints:
  - "Sentinel never promotes a replica whose `replica-priority` is 0."
  - "`SENTINEL FAILOVER mymaster` on any Sentinel starts a failover without waiting for the primary to fail."
checks:
  - name: 6380 can never be promoted
    run: redis-cli -p 6380 CONFIG GET replica-priority
    expect: |
      replica-priority
      0
  - name: every Sentinel names 6381 as the primary
    run: for p in 26379 26380 26381; do redis-cli -p $p SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | tail -1; done
    expect: |
      6381
      6381
      6381
    within: 20
  - name: 6381 is a primary
    run: redis-cli -p 6381 ROLE | head -1
    expect: master
    within: 20
solution: |
  redis-cli -p 6380 CONFIG SET replica-priority 0
  redis-cli -p 26379 SENTINEL FAILOVER mymaster
```
