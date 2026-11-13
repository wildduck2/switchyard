---
id: failovers-that-go-wrong
title: Failovers that go wrong
summary: "Break a Sentinel failover three ways and read each outcome in the logs: a lone Sentinel that sees the primary down but can't win a vote, a leader that crashes right after promoting a replica, which SENTINEL SIMULATE-FAILURE makes happen on demand, and a primary stuck in a Lua script, which Sentinel kills when it can and fails over when it can't."
minutes: 40
objectives:
  - Show that the quorum only detects a failure, and that a failover needs the votes of a majority of all Sentinels
  - Crash a Sentinel right after its promotion with SENTINEL SIMULATE-FAILURE, and follow how the others finish the job in a later epoch
  - Explain how Sentinel handles a primary that answers BUSY, when SCRIPT KILL saves it and when only a failover does
sources:
  - title: "High availability with Redis Sentinel"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/sentinel/
  - title: "SCRIPT KILL"
    url: https://redis.io/docs/latest/commands/script-kill/
  - title: "DEBUG"
    url: https://redis.io/docs/latest/commands/debug/
---

## One machine again

The drills in this lesson don't need three machines. Each one breaks Sentinel itself, or a server in a way that Sentinel has to answer, so `rlab` runs everything on one: the lab server on 6379 as the primary, two replicas, and three Sentinels with a quorum of 2. Start from a clean lab:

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

6380 has the lowest priority, so every failover in this lesson that succeeds picks it.

## A quorum is not a majority

Two numbers decide a failover:

- The **quorum**, 2 here, is how many Sentinels must agree that the primary is down before it counts as **ODOWN**, objectively down. It only decides whether there's a failure.
- The **majority** of all the Sentinels that know each other, 2 of 3 here, must vote for one Sentinel before it may run the failover. A failover always needs a majority, whatever the quorum is.

The documentation's example: with five Sentinels and a quorum of 2, two Sentinels are enough to see the primary down, but the failover still needs three votes.

Stop two of the three Sentinels. A Sentinel takes `SHUTDOWN`, like a server:

```console runnable
$ redis-cli -p 26380 SHUTDOWN

$ redis-cli -p 26381 SHUTDOWN

$ i=0; until [ "$(redis-cli -p 26379 SENTINEL SENTINELS mymaster | grep -c s_down)" = 2 ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli -p 26379 SENTINEL SENTINELS mymaster | paste - - | awk '$1 == "port" || $1 == "flags"'
port	26380
flags	s_down,sentinel,disconnected
port	26381
flags	s_down,sentinel,disconnected

$ redis-cli -p 26379 SENTINEL CKQUORUM mymaster
(error) NOQUORUM 1 usable Sentinels. Not enough available Sentinels to reach the specified quorum for this master. Not enough available Sentinels to reach the majority and authorize a failover
```

26379 still lists the two others: it never forgets a Sentinel it has met. After 5 seconds without an answer, it flags them `s_down`, and `disconnected`, since nothing listens on their ports anymore. `CKQUORUM` counts what's left and names two problems: one usable Sentinel can't reach the quorum of 2, and one of three is no majority.

One Sentinel can't reach a quorum of 2 either, so it wouldn't even see the primary down. Lower the quorum to 1, so it can:

```console runnable
$ redis-cli -p 26379 SENTINEL SET mymaster quorum 1
OK

$ redis-cli -p 26379 SENTINEL CKQUORUM mymaster
(error) NOQUORUM 1 usable Sentinels. Not enough available Sentinels to reach the majority and authorize a failover
```

The quorum problem is gone from the answer, but `CKQUORUM` still refuses, because it checks the majority too. Freeze the primary for 25 seconds and watch 26379 try anyway:

```console runnable
$ (redis-cli DEBUG SLEEP 25 > /dev/null &)

$ s=$(date +%s); i=0; until grep -q failover-abort-not-elected /var/lib/rlab/26379/log || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done; echo "gave up after $(( $(date +%s) - s )) s"
gave up after 15 s

$ grep -E '\+(sdown master|odown|new-epoch|try-failover|vote-for-leader)|-failover-abort' /var/lib/rlab/26379/log | cut -d ' ' -f 5,7-
22:11:20.295 +sdown master mymaster 127.0.0.1 6379
22:11:20.296 +odown master mymaster 127.0.0.1 6379 #quorum 1/1
22:11:20.296 +new-epoch 1
22:11:20.296 +try-failover master mymaster 127.0.0.1 6379
22:11:20.300 +vote-for-leader 45d5ca93e652e8762869f3aada1ac51f1a6c9256 1
22:11:30.609 -failover-abort-not-elected master mymaster 127.0.0.1 6379

$ redis-cli -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster
1) "127.0.0.1"
2) "6379"
```

Line by line:

- **`+sdown master`**, then **`+odown`** with `#quorum 1/1`, in the same millisecond: alone, 26379 meets the quorum of 1, so the primary is objectively down as soon as 26379 thinks so.
- **`+new-epoch 1`** and **`+try-failover`**: it opens epoch 1 and starts a failover.
- **`+vote-for-leader`** with its own ID: it votes for itself and asks the other two for their votes. Nobody answers.
- **`-failover-abort-not-elected`**: eleven seconds later, it gives up. One vote of three isn't a majority.

The primary is still 6379. Lowering the quorum let a lone Sentinel *detect* a failure, but it could never *act* on it. That is the point of the majority: a Sentinel cut off with the primary, like S1 in the last lesson, sees the same as this one and must not promote anything.

The frozen primary wakes up at the end of its 25 seconds, and 26379 takes back its opinion:

```console runnable
$ redis-cli PING
PONG

$ i=0; until grep -q -- '-odown master' /var/lib/rlab/26379/log || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; grep -E -- '-(sdown|odown) master' /var/lib/rlab/26379/log | cut -d ' ' -f 5,7-
22:11:40.169 -sdown master mymaster 127.0.0.1 6379
22:11:40.169 -odown master mymaster 127.0.0.1 6379
```

`redis-cli PING` waited for the end of `DEBUG SLEEP` and got its answer. If the primary had stayed down, 26379 would have tried again, in a new epoch, after twice the `failover-timeout`, and failed again for the same reason.

## A leader that crashes halfway

A failover takes several steps, and the leader can die between any two of them. Sentinel has a command that makes that happen on purpose, for testing: `SENTINEL SIMULATE-FAILURE`. `help` lists the two crashes it can arrange:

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

$ redis-cli -p 26379 SENTINEL SIMULATE-FAILURE help
1) "crash-after-election"
2) "crash-after-promotion"
```

- **`crash-after-election`**: the Sentinel exits as soon as it wins a vote, before it changes anything.
- **`crash-after-promotion`**: it exits right after it has sent `REPLICAOF NO ONE` to the replica it picked, before it reconfigures the other replicas or announces the new primary.

The second is the nasty one: a replica has been promoted, and no Sentinel has told anyone. To be sure 26379 is the one that leads, give it a quorum of 1 and a `down-after-milliseconds` of 2 seconds. It then sees the primary down, alone, three seconds before the others, and asks for their votes first. Each Sentinel gives its vote to the first one that asks in an epoch:

```console runnable
$ redis-cli -p 26379 SENTINEL SET mymaster quorum 1 down-after-milliseconds 2000
OK

$ redis-cli -p 26379 SENTINEL SIMULATE-FAILURE crash-after-promotion
OK
```

Freeze the primary for 45 seconds, and wait until 26379 stops answering:

```console runnable
$ (redis-cli DEBUG SLEEP 45 > /dev/null &)

$ s=$(date +%s); i=0; until ! redis-cli -p 26379 PING > /dev/null 2>&1 || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done; echo "26379 crashed after $(( $(date +%s) - s )) s"; tail -1 /var/lib/rlab/26379/log | cut -d ' ' -f 5,7-
26379 crashed after 4 s
22:11:57.645 Sentinel CRASH because of SENTINEL simulate-failure

$ redis-cli -p 6380 ROLE | head -1
master

$ redis-cli -p 6381 ROLE | sed -n 2,3p
127.0.0.1
6379

$ redis-cli -p 26380 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster
1) "127.0.0.1"
2) "6379"
```

This is the half-done state. 6380 is a primary now, with no replicas. 6381 still follows the frozen 6379, and 26380 still names 6379 as the primary. A client that asks 26380 for the primary would be sent to a server that doesn't answer.

The two remaining Sentinels are a majority of the three, so they can finish. But they voted for 26379 in epoch 1, and a Sentinel that voted for another one waits before it starts a failover of its own: twice the `failover-timeout`, 20 seconds here. Wait until 26380 names a new primary, then read its log:

```console runnable
$ s=$(date +%s); i=0; until [ "$(redis-cli -p 26380 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | tail -1)" = 6380 ] || [ $i -ge 400 ]; do sleep 0.1; i=$((i+1)); done; echo "26380 names 6380 after another $(( $(date +%s) - s )) s"
26380 names 6380 after another 20 s

$ i=0; until [ "$(grep -l failover-end /var/lib/rlab/2638[01]/log | wc -l)" = 1 ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done

$ grep -E 'vote-for-leader|Next failover delay|\+(new-epoch|elected-leader|selected-slave|failover-end|switch-master)' /var/lib/rlab/26380/log /var/lib/rlab/26381/log | cut -d ' ' -f 1,5,7- | sed 's|/var/lib/rlab/||; s|/log:[0-9]*:X||'
26380 22:11:56.622 +new-epoch 1
26380 22:11:56.623 +vote-for-leader fc910701f04dda8c1d6c107babccc6f8a2d0bc0e 1
26380 22:12:00.608 Next failover delay: I will not start a failover before Fri Nov 13 22:12:17 2026
26380 22:12:17.195 +new-epoch 2
26380 22:12:17.198 +vote-for-leader 03d607e587802a38295f1c37151b96dea759a76c 2
26380 22:12:17.215 Next failover delay: I will not start a failover before Fri Nov 13 22:12:37 2026
26380 22:12:17.451 +switch-master mymaster 127.0.0.1 6379 127.0.0.1 6380
26381 22:11:56.622 +new-epoch 1
26381 22:11:56.624 +vote-for-leader fc910701f04dda8c1d6c107babccc6f8a2d0bc0e 1
26381 22:11:59.630 Next failover delay: I will not start a failover before Fri Nov 13 22:12:17 2026
26381 22:12:17.187 +new-epoch 2
26381 22:12:17.191 +vote-for-leader 03d607e587802a38295f1c37151b96dea759a76c 2
26381 22:12:17.251 +elected-leader master mymaster 127.0.0.1 6379
26381 22:12:17.315 +selected-slave slave 127.0.0.1:6380 127.0.0.1 6380 @ mymaster 127.0.0.1 6379
26381 22:12:18.510 +failover-end master mymaster 127.0.0.1 6379
26381 22:12:18.510 +switch-master mymaster 127.0.0.1 6379 127.0.0.1 6380
```

The first wait gives the leader time to finish. Then the two logs, side by side:

- **Epoch 1**: both voted for the same ID, 26379's. A few seconds later, when each saw the primary down itself, it logged `Next failover delay`: it won't start a failover of its own before the time it names, about 20 seconds after its vote.
- **Epoch 2**: at that time, both opened epoch 2 and voted for the same Sentinel, the one that logs `+elected-leader`. The one that lost logged a new `Next failover delay`, since it voted for someone else again.
- The leader ran the failover again, from the start. **`+selected-slave`** shows it picked 6380 again, the replica with the lowest priority, which was already a primary.
- The other Sentinel logged **`+switch-master`** first. The leader announces the new primary in its hello messages as soon as it has promoted it, and logs `+switch-master` itself only at **`+failover-end`**, once it has pointed the other replicas at 6380.

What it costs: for about 20 seconds after the promotion, the Sentinels gave out the old address, and 6380 took no writes from anyone who asked them. Nothing was lost, because nothing could be written. And the configuration that wins is the one from epoch 2, which every Sentinel takes over epoch 1's.

The old primary wakes up at the end of its 45 seconds. As in the first lesson, a Sentinel turns it into a replica:

```console runnable
$ i=0; until [ "$(redis-cli ROLE | sed -n 4p)" = connected ] || [ $i -ge 600 ]; do sleep 0.1; i=$((i+1)); done; redis-cli ROLE | head -3
slave
127.0.0.1
6380

$ redis-cli -p 26380 SENTINEL MASTER mymaster | paste - - | grep -E '^(ip|port|config-epoch)\s'
ip	127.0.0.1
port	6380
config-epoch	2
```

## A primary stuck in a script

A Lua script runs to its end before the server does anything else. A script that never ends blocks the server, and after `busy-reply-threshold` milliseconds the server answers every other command with a `BUSY` error, except `SCRIPT KILL` and `SHUTDOWN NOSAVE`.

The documentation describes how Sentinel handles that: when a primary answers `BUSY` and Sentinel already holds it down, it sends `SCRIPT KILL`. That works only if the script hasn't written anything. If the primary stays busy, it is failed over like any other.

Start fresh. The other two Sentinels get a `down-after-milliseconds` of 30 seconds this time. If all three waited the same 5 seconds, they would hold the primary down together and could fail it over before the `SCRIPT KILL` took effect, which can happen on a real system too. Here, only 26379 reacts at first:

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

$ redis-cli -p 26380 SENTINEL SET mymaster down-after-milliseconds 30000
OK

$ redis-cli -p 26381 SENTINEL SET mymaster down-after-milliseconds 30000
OK

$ redis-cli CONFIG GET busy-reply-threshold
1) "busy-reply-threshold"
2) "5000"
```

The server starts answering `BUSY` after 5 seconds of script. Run a script that loops forever and writes nothing, in the background, with its answer going to ~/stuck.txt. Then wait for that answer:

```console runnable
$ rm -f ~/stuck.txt; (redis-cli EVAL "while true do end" 0 < /dev/null > ~/stuck.txt 2>&1 &)

$ s=$(date +%s); i=0; until [ -s ~/stuck.txt ] || [ $i -ge 300 ]; do sleep 0.1; i=$((i+1)); done; echo "the script ended after $(( $(date +%s) - s )) s"; cat ~/stuck.txt
the script ended after 7 s
ERR Script killed by user with SCRIPT KILL... script: 694a5fe1ddb97a4c6a1bf299d9537c7d3d0f84e7, on @user_script:1.

$ redis-cli INFO commandstats | grep -o 'cmdstat_script|kill:calls=[0-9]*'
cmdstat_script|kill:calls=1

$ i=0; until grep -q -- '-sdown master' /var/lib/rlab/26379/log || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; grep -E -- '[-+](sdown|odown) master' /var/lib/rlab/26379/log | cut -d ' ' -f 5,7-
22:13:12.766 +sdown master mymaster 127.0.0.1 6379
22:13:14.080 -sdown master mymaster 127.0.0.1 6379

$ redis-cli -p 26380 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | tail -1
6379
```

After about 5 seconds of script, 26379's `PING` got `BUSY`, which isn't a valid answer, so it held the primary down. With the next `BUSY`, it sent `SCRIPT KILL`: the client running the script got "Script killed by user with SCRIPT KILL", and `INFO commandstats` counted one call, though nobody typed it. The primary answered again, 26379 took back its `+sdown` with `-sdown`, and there was no failover: with the other two still waiting out their 30 seconds, nobody reached the quorum of 2, and no `+odown` was ever logged.

Now a script that writes a key before it loops. Once it has written, killing it would leave half its work done, which a script must never do, so `SCRIPT KILL` refuses:

```console runnable
$ rm -f ~/stuck.txt; (redis-cli EVAL "redis.call('SET', 'stuck', 1) while true do end" 0 < /dev/null > ~/stuck.txt 2>&1 &)

$ i=0; until redis-cli PING 2>&1 | grep -q BUSY || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done; redis-cli PING
(error) BUSY Redis is busy running a script. You can only call SCRIPT KILL or SHUTDOWN NOSAVE.

$ redis-cli SCRIPT KILL
(error) UNKILLABLE Sorry the script already executed write commands against the dataset. You can either wait the script termination or kill the server in a hard way using the SHUTDOWN NOSAVE command.
```

`UNKILLABLE`: Sentinel gets the same answer to its own `SCRIPT KILL`. The primary stays busy, so once the other two Sentinels' 30 seconds are up, they agree with 26379 and fail it over:

```console runnable
$ s=$(date +%s); i=0; until [ "$(redis-cli -p 26380 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | tail -1)" = 6380 ] || [ $i -ge 400 ]; do sleep 0.1; i=$((i+1)); done; echo "6380 is the primary after another $(( $(date +%s) - s )) s"
6380 is the primary after another 27 s

$ redis-cli -p 6380 GET stuck
(nil)

$ redis-cli PING
(error) BUSY Redis is busy running a script. You can only call SCRIPT KILL or SHUTDOWN NOSAVE.
```

6380 doesn't have `stuck`. A script's writes reach the replicas when the script ends, as one transaction, and this one never ended. The old primary is still running its script, still answering `BUSY` to everyone. The only way out is the one its error names: `SHUTDOWN NOSAVE`, which stops the server without saving, so the half-done script never reaches the disk either:

```console runnable
$ redis-cli SHUTDOWN NOSAVE

$ cat ~/stuck.txt
Error: Server closed the connection
```

The client that ran the script lost its connection. Start the lab server again, as the course starts it, and Sentinel turns it into a replica of 6380:

```console runnable
$ sudo runuser -u redis -- redis-server /etc/redis/redis.conf --daemonize yes --pidfile /run/redis/redis-server.pid

$ i=0; until [ "$(redis-cli ROLE 2> /dev/null | sed -n 4p)" = connected ] || [ $i -ge 400 ]; do sleep 0.1; i=$((i+1)); done; redis-cli ROLE | head -3
slave
127.0.0.1
6380
```

## Putting the lab back

```console runnable
$ rlab stop

$ redis-cli REPLICAOF NO ONE
OK

$ redis-cli CONFIG REWRITE
OK
```

## Practice

```quiz
id: fw-quorum-majority
question: "Five Sentinels watch a primary with a quorum of 2. Two of them see the primary down. What happens?"
options:
  - "Those two fail it over, since they meet the quorum"
  - text: "The primary is objectively down, but the failover needs a leader elected by a majority, three of the five"
    correct: true
  - "Nothing, until all five agree"
  - "The two Sentinels raise the quorum to 3"
explain: The quorum decides that the primary is down. Authorizing the failover always takes a majority of all the Sentinels.
```

```quiz
id: fw-lone-sentinel
question: "Only one Sentinel of three is still running. Its quorum is lowered to 1, and the primary freezes. What does its log show?"
options:
  - "+switch-master, after a failover it ran alone"
  - "Nothing: a quorum of 1 can't be met"
  - text: "+odown, +try-failover and a vote for itself, then -failover-abort-not-elected, and the primary stays the same"
    correct: true
  - "-odown at once, since the other Sentinels disagree"
explain: The lone Sentinel can detect the failure but not act on it. Without a majority of votes, it aborts.
```

```quiz
id: fw-ckquorum
question: "After the quorum is lowered to 1 with only one Sentinel of three left, what does SENTINEL CKQUORUM answer?"
options:
  - "OK, because one Sentinel meets a quorum of 1"
  - text: "NOQUORUM, because one usable Sentinel isn't a majority, and a failover couldn't be authorized"
    correct: true
  - "An error, because the other Sentinels can't be reached"
  - "OK, but only for SENTINEL FAILOVER"
explain: CKQUORUM checks both the quorum and the majority. That's what makes it useful in monitoring.
```

```quiz
id: fw-simulate
question: "What does SENTINEL SIMULATE-FAILURE crash-after-promotion do?"
options:
  - "It crashes the primary after a replica is promoted"
  - text: "The next time this Sentinel leads a failover, it exits right after sending REPLICAOF NO ONE to the replica it picked"
    correct: true
  - "It promotes a replica and then crashes it"
  - "It simulates a failover without changing any server"
explain: It is a testing command that makes the leader die at the worst moment, with a replica promoted and nobody told.
```

```quiz
id: fw-half-done
question: "The leader crashed right after promoting 6380. What do the other Sentinels and the other replica see right then?"
options:
  - "They take 6380 as the primary at once"
  - text: "They still name the old primary, and the other replica still follows it, until another Sentinel runs the failover again in a later epoch"
    correct: true
  - "They demote 6380, because its promotion wasn't announced"
  - "They wait for the leader to restart"
explain: The leader never announced the new configuration, so nobody else knows about it. The next leader starts the failover over and can pick the same replica.
```

```quiz
id: fw-delay
question: "Why did the remaining Sentinels wait about 20 seconds before they finished the failover?"
options:
  - "down-after-milliseconds was 20 seconds"
  - text: "They had voted for another Sentinel in that epoch, and they won't start a failover of their own before twice the failover-timeout"
    correct: true
  - "The primary was still frozen"
  - "They wait for the crashed Sentinel to restart"
explain: The log says so in "Next failover delay". It keeps several Sentinels from running competing failovers back to back.
```

```quiz
id: fw-busy-kill
question: "A primary has been running a script that writes nothing for longer than busy-reply-threshold. What does Sentinel do?"
options:
  - "Fails it over right away"
  - text: "Once it holds the primary down, it sends SCRIPT KILL, which succeeds, and the primary answers again"
    correct: true
  - "Sends SHUTDOWN NOSAVE"
  - "Nothing, because BUSY counts as a valid answer"
explain: BUSY isn't a valid answer, so the primary goes subjectively down. Sentinel then tries SCRIPT KILL, which works only for a script that hasn't written.
```

```quiz
id: fw-unkillable
question: "The script wrote a key before it started looping, and the primary was failed over. Does the new primary have that key?"
options:
  - "Yes: the write was replicated when it happened"
  - text: "No: a script's writes reach the replicas when the script ends, and this one never ended"
    correct: true
  - "Yes, after SHUTDOWN NOSAVE flushes it"
  - "Only if the replica was in sync"
explain: Script effects are sent to the replicas as one transaction at the end. SHUTDOWN NOSAVE then ends the old primary without saving, so the write is gone everywhere.
```

```task
id: fw-majority
title: A failover with no majority
goal: |
  Three Sentinels watch the lab server as `mymaster`, on 26379, 26380 and 26381. Leave the Sentinel on 26379 as the only one running, and make it try a failover it can't win: its log must record the attempt as aborted because it wasn't elected. 6379 must still be the primary afterwards.
setup: |
  redis-cli PING 2>&1 | grep -q BUSY && redis-cli SCRIPT KILL > /dev/null 2>&1
  redis-cli PING 2>&1 | grep -q BUSY && redis-cli SHUTDOWN NOSAVE > /dev/null 2>&1
  [ "$(redis-cli PING 2> /dev/null)" = PONG ] || sudo runuser -u redis -- redis-server /etc/redis/redis.conf --daemonize yes --pidfile /run/redis/redis-server.pid
  i=0; until [ "$(redis-cli PING 2> /dev/null)" = PONG ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
  rlab stop > /dev/null 2>&1
  redis-cli REPLICAOF NO ONE > /dev/null
  redis-cli CONFIG SET min-replicas-to-write 0 > /dev/null
  redis-cli CONFIG REWRITE > /dev/null
  rlab replicas 2 > /dev/null
  redis-cli -p 6380 CONFIG SET replica-priority 10 > /dev/null
  rlab sentinel 3 > /dev/null
hints:
  - "`redis-cli -p 26380 SHUTDOWN` stops a Sentinel."
  - "Alone, 26379 can't meet a quorum of 2. `SENTINEL SET mymaster quorum 1` on it."
  - "Then make the primary stop answering for longer than the attempt takes: `(redis-cli DEBUG SLEEP 25 > /dev/null &)`."
checks:
  - name: 26380 and 26381 are stopped
    run: 'for p in 26380 26381; do redis-cli -p $p PING 2>&1; done'
    expect: |
      Could not connect to Redis at 127.0.0.1:26380: Connection refused
      Could not connect to Redis at 127.0.0.1:26381: Connection refused
  - name: 26379 tried and gave up for want of votes
    run: grep -o 'failover-abort-not-elected master mymaster' /var/lib/rlab/26379/log | head -1
    expect: failover-abort-not-elected master mymaster
    within: 40
  - name: the primary is still 6379
    run: redis-cli -p 26379 SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | tail -1
    expect: "6379"
solution: |
  redis-cli -p 26380 SHUTDOWN
  redis-cli -p 26381 SHUTDOWN
  redis-cli -p 26379 SENTINEL SET mymaster quorum 1
  (redis-cli DEBUG SLEEP 25 > /dev/null &)
```

```task
id: fw-crash
title: Crash the leader after its promotion
goal: |
  Three Sentinels watch the lab server as `mymaster`. Arrange for the Sentinel on 26379 to lead the next failover and to crash right after it promotes a replica, then make that failover happen. The other two Sentinels should finish it, with 6380 as the new primary.
setup: |
  redis-cli PING 2>&1 | grep -q BUSY && redis-cli SCRIPT KILL > /dev/null 2>&1
  redis-cli PING 2>&1 | grep -q BUSY && redis-cli SHUTDOWN NOSAVE > /dev/null 2>&1
  [ "$(redis-cli PING 2> /dev/null)" = PONG ] || sudo runuser -u redis -- redis-server /etc/redis/redis.conf --daemonize yes --pidfile /run/redis/redis-server.pid
  i=0; until [ "$(redis-cli PING 2> /dev/null)" = PONG ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
  rlab stop > /dev/null 2>&1
  redis-cli REPLICAOF NO ONE > /dev/null
  redis-cli CONFIG SET min-replicas-to-write 0 > /dev/null
  redis-cli CONFIG REWRITE > /dev/null
  rlab replicas 2 > /dev/null
  redis-cli -p 6380 CONFIG SET replica-priority 10 > /dev/null
  rlab sentinel 3 > /dev/null
hints:
  - "`SENTINEL SIMULATE-FAILURE crash-after-promotion` on 26379."
  - "To make 26379 the leader, let it see the primary down first: on 26379 only, `SENTINEL SET mymaster quorum 1 down-after-milliseconds 2000`."
  - "Then freeze the primary for long enough: `(redis-cli DEBUG SLEEP 45 > /dev/null &)`."
checks:
  - name: 26379 crashed
    run: redis-cli -p 26379 PING 2>&1
    expect: "Could not connect to Redis at 127.0.0.1:26379: Connection refused"
    within: 20
  - name: it crashed on purpose, after the promotion
    run: grep -o 'Sentinel CRASH because of SENTINEL simulate-failure' /var/lib/rlab/26379/log
    expect: Sentinel CRASH because of SENTINEL simulate-failure
  - name: the others finished the failover to 6380, in epoch 2
    run: 'redis-cli -p 26380 SENTINEL MASTER mymaster | paste - - | grep -E "^(port|config-epoch)\s"'
    expect: |
      port	6380
      config-epoch	2
    within: 40
solution: |
  redis-cli -p 26379 SENTINEL SET mymaster quorum 1 down-after-milliseconds 2000
  redis-cli -p 26379 SENTINEL SIMULATE-FAILURE crash-after-promotion
  (redis-cli DEBUG SLEEP 45 > /dev/null &)
```

```task
id: fw-busy
title: Let Sentinel kill the script
goal: |
  Three Sentinels watch the lab server as `mymaster`. Run a Lua script on it that loops forever and writes nothing, from a client in the background whose output goes to ~/stuck.txt, and let Sentinel stop the script, not you. There must be no failover: 6379 is still the primary when the script has been killed.
setup: |
  redis-cli PING 2>&1 | grep -q BUSY && redis-cli SCRIPT KILL > /dev/null 2>&1
  redis-cli PING 2>&1 | grep -q BUSY && redis-cli SHUTDOWN NOSAVE > /dev/null 2>&1
  [ "$(redis-cli PING 2> /dev/null)" = PONG ] || sudo runuser -u redis -- redis-server /etc/redis/redis.conf --daemonize yes --pidfile /run/redis/redis-server.pid
  i=0; until [ "$(redis-cli PING 2> /dev/null)" = PONG ] || [ $i -ge 150 ]; do sleep 0.1; i=$((i+1)); done
  rlab stop > /dev/null 2>&1
  redis-cli REPLICAOF NO ONE > /dev/null
  redis-cli CONFIG SET min-replicas-to-write 0 > /dev/null
  redis-cli CONFIG REWRITE > /dev/null
  rlab replicas 2 > /dev/null
  redis-cli -p 6380 CONFIG SET replica-priority 10 > /dev/null
  rlab sentinel 3 > /dev/null
  rm -f /home/learner/stuck.txt
hints:
  - "`(redis-cli EVAL \"while true do end\" 0 < /dev/null > ~/stuck.txt 2>&1 &)` runs it in the background."
  - "If all three Sentinels hold the primary down at once, they may fail it over before the kill lands. Give 26380 and 26381 a longer `down-after-milliseconds` first."
checks:
  - name: the script was killed with SCRIPT KILL
    run: grep -o 'Script killed by user with SCRIPT KILL' ~/stuck.txt
    expect: Script killed by user with SCRIPT KILL
    within: 40
  - name: 26379 had held the primary down
    run: grep -c '+sdown master mymaster' /var/lib/rlab/26379/log
    expect: "1"
  - name: no failover
    run: 'for p in 26379 26380 26381; do redis-cli -p $p SENTINEL GET-MASTER-ADDR-BY-NAME mymaster | tail -1; done | sort -u'
    expect: "6379"
solution: |
  redis-cli -p 26380 SENTINEL SET mymaster down-after-milliseconds 30000
  redis-cli -p 26381 SENTINEL SET mymaster down-after-milliseconds 30000
  (redis-cli EVAL "while true do end" 0 < /dev/null > ~/stuck.txt 2>&1 &)
```
