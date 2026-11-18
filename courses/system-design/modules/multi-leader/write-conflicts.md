---
id: write-conflicts
title: "Write conflicts"
summary: "A write conflict is two writes to the same key that are concurrent -- neither writer had seen the other's write when it wrote -- so there is no natural order between them and no single answer to what the value should be. Single-leader never has them because one node orders every write; multi-leader has them whenever two leaders accept writes to the same data without talking first. This lesson pins down what concurrent means, then induces a conflict the surest way there is: partition two leaders, write a different value to the same key on each, heal, and replicate. You watch the leaders converge not on a value but on the fact that there are two, and you capture both versions as evidence."
minutes: 30
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Define a write conflict and state precisely when two writes count as concurrent"
  - Induce a write conflict between two leaders with a partition and concurrent writes to one key
  - Capture both conflicting versions and show both leaders converge on the conflict rather than a value
  - Explain why multi-leader detects conflicts asynchronously instead of refusing the write up front
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Replication (Handling Write Conflicts)"
    url: https://dataintensive.net/
resources:
  - title: "Jepsen analyses -- how distributed systems behave under partition"
    url: https://jepsen.io/analyses
    kind: article
    note: "Real multi-leader and leaderless systems tested exactly this way: partition, write, heal, inspect."
---

A **write conflict** is the thing single-leader replication was quietly protecting you from. Two
writes land on the same key -- the same row, the same document, the same cell -- and there is no fact
about which one happened first, so there is no single correct value to keep. One leader thinks the
title is "Pizza Night", another thinks it is "Film Night", and both are right from where they stand.

The word that makes this precise is **concurrent**. Two writes are concurrent when neither
*happened-before* the other -- when neither writer had seen the other's write at the moment it wrote.
If you set the title, I read your value, and then I change it, my write is not concurrent with yours:
mine happened after yours, I was reacting to it, and "mine wins" is the obviously right answer. But if
we both set the title at the same instant, each ignorant of the other, the writes are concurrent.
There is no "after" to appeal to. Concurrency is not about wall-clock time -- two writes a week apart
are still concurrent if neither writer ever saw the other's -- it is about *information*: did this
write know about that one?

Single-leader makes concurrency impossible by funnelling every write through one node. That node sees
every write in some order and stamps that order on them, so for any two writes, one provably came
after the other. Multi-leader removes the funnel. Each leader applies its local writes immediately,
without checking with the others, so two leaders can each accept a write to the same key while neither
has heard of the other's -- the definition of concurrent -- and the conflict is baked in before either
leader knows it exists.

```mermaid
sequenceDiagram
    participant W as leader west
    participant E as leader east
    Note over W,E: link is cut (partition)
    W->>W: set title = "Pizza Night"
    E->>E: set title = "Film Night"
    Note over W,E: neither write has seen the other -> concurrent
    Note over W,E: link heals, leaders replicate
    W-->>E: here is my write: title = "Pizza Night"
    E-->>W: here is my write: title = "Film Night"
    Note over W,E: each receives a write that conflicts with one<br/>it already applied -> write conflict
```

## Detect late, not up front

There is a tempting way to avoid all of this: have a leader, before it accepts a write, check with the
other leaders that nobody else is writing the same key. If someone is, refuse the write. That makes
conflicts impossible again -- but notice what it costs. The leader now has to reach the other leaders
*synchronously, on every write*, which is the wide-area round trip the previous lesson measured, paid
on every write, with the write refused if a leader is unreachable. You have rebuilt single-leader's
coordination and thrown away both things multi-leader was for: local latency and write availability
under a partition. If you want synchronous conflict prevention, you want a single leader.

So multi-leader does the opposite. It **accepts the write locally and detects the conflict later**,
when the leaders replicate and a leader receives a write that disagrees with one it already holds.
Conflict detection is asynchronous. That is the deal: you keep local, always-available writes, and in
exchange conflicts are discovered after the fact and have to be resolved after the fact -- which is the
next lesson. This lesson is only about making the conflict happen and seeing both versions survive.

## Two leaders, one key, a partition

A conflict needs two concurrent writes, and the surest way to force concurrency is to cut the leaders
apart so neither *can* have seen the other's write. Stand up two leaders with a tiny append-only store
-- each write is a line `origin|key|value` in `/data/log` -- and the networking tools `netsim` drives.

```console runnable
$ docker network create dc
a3c168779f126e3132a3c142e958f9e808ac9a48a28ccca803497e4294445928
$ docker run -d --name west --cap-add NET_ADMIN --network dc alpine:3.21 \
    sh -c 'apk add --no-cache iptables iproute2 >/dev/null 2>&1; mkdir -p /data; : > /data/log; tail -f /dev/null'
9ae4eef13354adf10a7e420a68a977cba8b7616a01b34cb44cefa265dcae38fc
$ docker run -d --name east --cap-add NET_ADMIN --network dc alpine:3.21 \
    sh -c 'apk add --no-cache iptables iproute2 >/dev/null 2>&1; mkdir -p /data; : > /data/log; tail -f /dev/null'
5614a3da105236482e8b768c0fec32d2f3fffda8494fcada09e4970996272cee
$ wait-for "docker exec west sh -c 'command -v iptables >/dev/null && test -f /data/log'" --timeout 60
$ wait-for "docker exec east sh -c 'command -v iptables >/dev/null && test -f /data/log'" --timeout 60
wait-for: timed out after 60s waiting for: docker exec east sh -c 'command -v iptables >/dev/null && test -f /data/log'
--- last attempt ---
```

First, a write that is *not* a conflict, to see the machinery working. Write a value on `west`,
replicate the log to `east`, and read it back there. Replication here is just the union of the two
logs -- each line carries its origin, so merging is concatenate-and-dedup:

```console runnable
$ docker exec west sh -c 'echo "west|venue|Downtown" >> /data/log'
$ docker exec west cat /data/log > /tmp/w.log
$ docker exec east cat /data/log > /tmp/e.log
$ cat /tmp/w.log /tmp/e.log | sort -u | docker exec -i east sh -c 'cat > /data/log'
$ docker exec east sh -c "grep '|venue|' /data/log | cut -d'|' -f3 | sort -u"
Downtown
```

One value for `venue` on `east`: `Downtown`. The write replicated cleanly because nothing on `east`
disagreed with it. That is the happy path, and it is most of the traffic in a real multi-leader system
-- most keys have a home region and are only written in one place.

Now force a conflict. Cut the link so the leaders cannot see each other, and write a *different* value
to the *same* key on each. `netsim partition` drops traffic both ways between the two:

```console runnable
$ netsim partition west east
netsim: partitioned west<->east
$ docker exec west sh -c 'echo "west|title|Pizza Night" >> /data/log'
$ docker exec east sh -c 'echo "east|title|Film Night" >> /data/log'
```

Each leader applied its own write immediately -- no round trip, no refusal, no sign anything is wrong.
From inside `west`, the title is "Pizza Night", full stop; from inside `east`, it is "Film Night", full
stop. Neither has any way to know the other exists, because that is exactly what the partition
guarantees. The two writes are concurrent by construction.

Heal the link and let the leaders replicate both ways. Each now receives a write to `title` that
disagrees with the one it already holds:

```console runnable
$ netsim heal west east
netsim: healed west<->east
$ docker exec west cat /data/log > /tmp/w.log
$ docker exec east cat /data/log > /tmp/e.log
$ cat /tmp/w.log /tmp/e.log | sort -u | docker exec -i west sh -c 'cat > /data/log'
$ cat /tmp/w.log /tmp/e.log | sort -u | docker exec -i east sh -c 'cat > /data/log'
```

Read the title on either leader and you get two values, not one:

```console runnable
$ docker exec west sh -c "grep '|title|' /data/log | cut -d'|' -f3 | sort -u"
Film Night
Pizza Night
$ docker exec east sh -c "grep '|title|' /data/log | cut -d'|' -f3 | sort -u"
Film Night
Pizza Night
```

Both leaders print both titles. This is the important and slightly unsettling result: the leaders
*did* converge -- they agree completely about the state of the world -- but what they converged on is
the fact that there are two concurrent writes to `title`, not a single value for it. Convergence does
not mean agreement on a value; it means agreement on the set of writes, conflicts included. Picking one
value out of the two is a separate step, and it is not replication's job -- it is conflict resolution's,
and nothing you have run so far does it.

Notice what did *not* happen. No write was lost: both "Pizza Night" and "Film Night" are present on
both leaders. No write was refused: each leader accepted its local write instantly. No leader crashed
or reported an error: a conflict is not a fault, it is data. The system is behaving exactly as designed;
it is the data model -- one key, two concurrent truths -- that now needs a decision.

## Capture both versions, then assert

The moment of conflict is transient, but its result -- both versions sitting in the merged log -- is
stable once the leaders have replicated. So you can capture both versions as evidence and assert the
invariant that defines the conflict: the same key resolved to two distinct values from two distinct
origins, and both leaders agree that is the case. That is what the task does. It is also, exactly, how
a tool like Jepsen tests a real multi-leader system: partition, write different values on each side,
heal, and inspect what survived.

```task
id: wc-induce-and-capture
title: "Induce a write conflict and capture both versions"
goal: |
  The setup has built a network `dc` with two leader containers `west` and `east`, each holding an
  empty append-only store at `/data/log` where one write is a line `origin|key|value`. The leaders are
  reachable and carry the tools `netsim` needs.

  Induce a write conflict on the key `title` and capture it:

  1. Partition the leaders with `netsim partition west east` so neither can see the other.
  2. On `west`, append `west|title|Pizza Night`. On `east`, append `east|title|Film Night`. These two
     writes are concurrent -- the partition guarantees neither writer saw the other.
  3. Heal with `netsim heal west east`, then replicate both ways by making each leader's `/data/log`
     the sorted union of both logs, so each leader holds every write.
  4. Capture the conflict: record the event `conflict` with `key=title`, and record the event `version`
     once with `origin=west` and once with `origin=east`, so the evidence shows both versions survived.

  After that, both leaders must hold two distinct values for `title` -- they converge on the conflict,
  not on a value.
folder: /home/learner/lab/multi-leader/conflict
hints:
  - "`netsim partition west east` cuts both directions; each leader then applies its own write locally with no round trip."
  - "Replicate by unioning the logs: `cat west.log east.log | sort -u` written back into each leader's /data/log."
  - "`cap conflict key=title` and `cap version origin=west` append JSON lines to /tmp/evidence.jsonl; `assert-evidence version --where origin=west` reads them back."
  - "Read the distinct values with `grep '|title|' /data/log | cut -d'|' -f3 | sort -u`."
setup: |
  : > /tmp/evidence.jsonl
  mkdir -p /home/learner/lab/multi-leader/conflict
  docker rm -f west east >/dev/null 2>&1
  docker network rm dc >/dev/null 2>&1
  docker network create dc >/dev/null
  docker run -d --name west --cap-add NET_ADMIN --network dc alpine:3.21 \
    sh -c 'apk add --no-cache iptables iproute2 >/dev/null 2>&1; mkdir -p /data; : > /data/log; tail -f /dev/null' >/dev/null
  docker run -d --name east --cap-add NET_ADMIN --network dc alpine:3.21 \
    sh -c 'apk add --no-cache iptables iproute2 >/dev/null 2>&1; mkdir -p /data; : > /data/log; tail -f /dev/null' >/dev/null
  wait-for "docker exec west sh -c 'command -v iptables >/dev/null && test -f /data/log'" --timeout 60
  wait-for "docker exec east sh -c 'command -v iptables >/dev/null && test -f /data/log'" --timeout 60
checks:
  - name: "a conflict on title was captured"
    run: assert-evidence conflict --where key=title >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the west version survived the merge"
    run: assert-evidence version --where origin=west >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the east version survived the merge"
    run: assert-evidence version --where origin=east >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "both leaders converged on two distinct values for title"
    run: W=$(docker exec west sh -c "grep '|title|' /data/log | cut -d'|' -f3 | sort -u | wc -l | tr -d ' '"); E=$(docker exec east sh -c "grep '|title|' /data/log | cut -d'|' -f3 | sort -u | wc -l | tr -d ' '"); test "$W" = 2 && test "$E" = 2 && echo CONVERGED
    expect: CONVERGED
    within: 20
solution: |
  netsim partition west east
  docker exec west sh -c 'echo "west|title|Pizza Night" >> /data/log'
  docker exec east sh -c 'echo "east|title|Film Night" >> /data/log'
  netsim heal west east
  docker exec west cat /data/log > /tmp/w.log
  docker exec east cat /data/log > /tmp/e.log
  cat /tmp/w.log /tmp/e.log | sort -u | docker exec -i west sh -c 'cat > /data/log'
  cat /tmp/w.log /tmp/e.log | sort -u | docker exec -i east sh -c 'cat > /data/log'
  cap conflict key=title
  cap version origin=west
  cap version origin=east
```

```console runnable
$ docker rm -f west east
west
east
$ docker network rm dc
dc
```

A write conflict is not an error; it is two concurrent writes with no order between them, and a healthy
multi-leader system produces them as a matter of course. Replication converges the leaders on the set
of writes -- both versions, side by side -- and then stops, because collapsing two versions into one is
a policy decision, not a mechanical one. The next lesson makes that decision three different ways and
shows what each one quietly throws away.

```quiz
id: wc-concurrent
question: "You set a key's value; I read your value and then change it. Separately, we both set the key at the same instant without either seeing the other. Which pair is a write conflict, and why?"
options:
  - text: "The second pair: our writes are concurrent because neither saw the other, so there is no happened-before order; the first pair is not a conflict because my write happened after yours"
    correct: true
  - text: "Both pairs, because any two writes to the same key always conflict"
    correct: false
  - text: "The first pair, because reading then writing is what creates a conflict"
    correct: false
  - text: "Neither, because conflicts only happen when writes are far apart in wall-clock time"
    correct: false
explain: "Concurrency is about information, not the clock. In the first pair my write saw yours -- it happened-after it -- so there is a clear order and 'mine wins' is correct; that is not a conflict. In the second pair neither write saw the other, so neither happened-before the other: they are concurrent, there is no order to appeal to, and that is exactly a write conflict. Two writes a week apart are still concurrent if neither writer ever saw the other's; two writes a millisecond apart are ordered if one read the other first."
```

```quiz
id: wc-detect-late
question: "Why does a multi-leader system accept a write locally and detect conflicts later, rather than checking the other leaders before accepting each write?"
options:
  - text: "Checking synchronously means a wide-area round trip on every write and refusing writes when a leader is unreachable -- which throws away the local latency and write availability multi-leader exists for"
    correct: true
  - text: "Synchronous checking is impossible to implement, so no system does it"
    correct: false
  - text: "Late detection is faster because it never has to resolve the conflict at all"
    correct: false
  - text: "The leaders cannot communicate once a write has been accepted"
    correct: false
explain: "Synchronous conflict prevention means every write waits for the other leaders to confirm nobody else is writing the same key -- the wide-area round trip on every write, and a refusal if a leader is down. That is single-leader's coordination rebuilt, and it discards both reasons to go multi-leader: local writes and availability under a partition. So multi-leader takes the opposite deal: accept locally and immediately, discover conflicts asynchronously when leaders replicate, and resolve them after the fact. If you actually want synchronous prevention, you want a single leader."
```

```quiz
id: wc-converge-on-conflict
question: "After the partition heals and the two leaders replicate, both print two values for `title`. What does that tell you about replication versus resolution?"
options:
  - text: "Replication converged the leaders on the full set of writes -- both versions survive on both nodes -- but it does not pick a winner; collapsing two concurrent versions into one is conflict resolution, a separate policy step"
    correct: true
  - text: "Replication failed, because a correct system would show one value everywhere"
    correct: false
  - text: "One leader is lagging and will eventually drop a value on its own"
    correct: false
  - text: "The two writes were not actually concurrent, since both survived"
    correct: false
explain: "The leaders agree completely -- that is convergence -- but what they agree on is that there are two concurrent writes to the key, not a single value for it. No write was lost, none was refused, nothing errored: a conflict is data, not a fault. Replication's job ends at 'both nodes hold the same set of writes'. Choosing one value, merging them, or keeping both is a policy decision that replication deliberately does not make, which is why nothing you ran resolved it. That decision is the next lesson."
```
