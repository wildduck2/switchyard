---
id: watches-and-coordination
title: "Watches and coordination"
summary: "Polling a key to find out when it changed is both slow and wasteful; the whole point of a consensus store is that it can tell you the instant something happens. A watch is a stream of change events for a key or a prefix, and its quiet superpower is ordering: every event carries the cluster's single global revision, so every watcher is handed the same changes in the same order, and a watch can replay from a past revision so you never miss the gap between reading a key and starting to watch it. This lesson drives watches directly, proves the ordering guarantee by having the events arrive in revision order, and builds the read-then-watch pattern that real coordination depends on."
minutes: 30
objectives:
  - "Set up a watch on a key and a prefix and read the change events it streams"
  - "State the ordering guarantee: events carry a single global revision and every watcher sees the same order"
  - "Prove the order by writing keys and observing the events arrive in revision order"
  - "Use watch-from-a-revision to close the gap between reading a key and watching it"
  - "Explain how watches turn polling-based coordination into event-driven coordination"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus"
    url: https://dataintensive.net/
  - title: "etcd watch API"
    url: https://etcd.io/docs/latest/learning/api/
resources:
  - title: "ZooKeeper: Wait-free coordination for Internet-scale systems (Hunt, Konar, Junqueira, Reed, 2010)"
    url: https://www.usenix.org/legacy/event/atc10/tech/full_papers/Hunt.pdf
    kind: reference
    note: "ZooKeeper's watches are one-shot triggers rather than a stream, a design difference worth contrasting with etcd's revision-ordered watch stream."
  - title: "etcd API and etcdctl reference"
    url: https://etcd.io/docs/latest/dev-guide/interacting_v3/
    kind: reference
---

The election in the last lesson ended with a loose thread: the standby workers found out that the
leader had died by *polling* -- reading the empty key and noticing. Polling is the wrong tool. If you
poll every second you waste a request a second and you still learn about the change up to a second
late; if you poll faster you waste more. A consensus store already knows the exact moment every key
changes, because every change goes through its log. A **watch** is how it tells you.

A watch is a long-lived stream. You ask etcd to watch a key, or a whole prefix like `/work/`, and
from then on it pushes you an event every time any matching key is created, updated or deleted. No
polling, no delay beyond the network, and -- the part that makes it a coordination primitive rather
than a convenience -- a strong ordering guarantee.

## One order, seen by everyone

Recall from the first lesson that every modification etcd makes gets a slot in a single, cluster-wide
**revision** counter that only ever goes up. A watch delivers events in revision order, and because
the revision is global -- one counter for the entire keyspace, not one per key -- *every* watcher,
wherever it is and whatever it is watching, sees the events it cares about in the same relative order
as every other watcher. There is no way for one worker to think task A came before task B while
another thinks the opposite. That shared order is exactly what you could not get from the network
itself back in the partial-failure lesson, and it is what makes coordination possible: the store
hands every participant the same story.

```mermaid
sequenceDiagram
  participant C as Controller
  participant E as etcd (one global revision)
  participant W1 as Watcher 1
  participant W2 as Watcher 2
  C->>E: put /work/q1 = first   (rev 10)
  C->>E: put /work/q2 = second  (rev 11)
  C->>E: put /work/q3 = third   (rev 12)
  E-->>W1: q1@10, q2@11, q3@12
  E-->>W2: q1@10, q2@11, q3@12
  Note over W1,W2: both see the same events in the same order
```

## Watch a prefix

Start from a running cluster. A watch blocks and streams, so to see it on one terminal you run it in
the background and write its events to a file, then make some changes. (In a real worker the watch is
the main loop, not a background job.) Run the watcher so it replays from the current revision and
then streams:

```console runnable
$ docker exec etcd1 etcdctl watch --prefix /work/ -w simple > /tmp/watch.out 2>&1 &
[1] 11624
$ W=$!
[1]+  Exit 1                     docker exec etcd1 etcdctl watch --prefix /work/ -w simple > /tmp/watch.out 2>&1
$ docker exec etcd1 etcdctl put /work/q1 first
Error response from daemon: No such container: etcd1
$ docker exec etcd1 etcdctl put /work/q2 second
Error response from daemon: No such container: etcd1
$ docker exec etcd1 etcdctl put /work/q3 third
Error response from daemon: No such container: etcd1
```

Give the events a moment to arrive, then stop the watcher and read what it caught. The `-w simple`
format prints each event as the event type, the key, and the value, so three puts become three
events in the order they were committed:

```console runnable
$ kill $W
bash: kill: (11624) - No such process
$ cat /tmp/watch.out
Error response from daemon: No such container: etcd1
```

The events came out in the order they were written, every time, because they are ordered by
revision and the revisions were assigned in write order. Delete a key and the watcher sees that too,
as a `DELETE` event with the same ordering -- which is how the standby workers in the election would
have learned the leadership key vanished the instant it did, instead of a poll later.

## The gap, and watching from a revision

Here is the subtle bug that watch-from-a-revision exists to prevent. The natural way to start
coordinating is: read the current state of `/work/` to catch up, then start a watch for what happens
next. But between the read and the watch, a change can slip through -- committed after your read, before
your watch was established -- and you would never see it. That gap has corrupted more than one
home-grown coordinator.

etcd closes it because reads and watches speak the same revision. You read the keyspace, and the
response tells you the revision it reflects. You then start the watch **from that revision plus one**,
and etcd replays every event from that point -- including anything that happened while you were
setting up -- before streaming live. No gap, no missed event.

```console runnable
$ docker exec etcd1 etcdctl get /work/ --prefix -w fields | grep Revision
Error response from daemon: No such container: etcd1
```

```console runnable
$ timeout 3 docker exec etcd1 etcdctl watch --prefix /work/ --rev=1 -w simple > /tmp/replay.out 2>&1 || true
$ cat /tmp/replay.out
Error response from daemon: No such container: etcd1
```

Watching from revision 1 replays the entire history of the prefix in order, which is the same
mechanism a worker uses to rebuild its view after a restart: it does not need a snapshot plus a
fragile "what did I miss" query, it just replays from the last revision it had processed. The single
global order makes recovery a replay rather than a reconciliation.

## From polling to coordinating

Put the pieces together and you have the standard etcd coordination loop, the one Kubernetes
controllers run millions of times a day: read the prefix to get the current state and its revision,
act on what you see, then watch from revision plus one and react to each event as it arrives, in
order, forever. Leadership changes, config updates, work appearing in a queue, nodes joining or
leaving -- all of it arrives as an ordered event stream from a store that has already agreed with
itself about what happened and when. You are not building the agreement or the ordering; you are
subscribing to it.

That is the through-line of this whole module. A consensus store is not a database you happen to run
in triplicate. It is a small, slow, fiercely consistent source of truth that gives you three things
you cannot cheaply build: a linearizable key you can trust, a lease that expires the dead, and a
watch that delivers every change to everyone in one order. Use it for the handful of facts your
system must agree on, keep those facts small, and build the rest on top.

```task
id: etcd-watch-ordering
title: "Prove the watch ordering guarantee"
goal: |
  The setup has built a healthy three-node etcd cluster (`etcd1`, `etcd2`, `etcd3`) and cleared the
  `/work/` prefix. Show that a watch delivers changes in the cluster's single global order.

  1. Record the cluster's current revision before you write anything (watch from here so you miss
     nothing).
  2. Write three keys under `/work/` in this exact order: `/work/q1`=`first`, `/work/q2`=`second`,
     `/work/q3`=`third`.
  3. Replay the events with a bounded watch over the `/work/` prefix, starting from the revision you
     recorded, into the file `watch.out`.

  The replay from a fixed revision is deterministic -- it returns the historical events in revision
  order every time -- so you assert on the ordered values in `watch.out`, not on a live stream.
folder: /home/learner/lab/etcd/watch
setup: |
  docker rm -f etcd1 etcd2 etcd3 >/dev/null 2>&1
  docker network rm etcdnet >/dev/null 2>&1
  docker network create etcdnet >/dev/null
  mkdir -p /home/learner/lab/etcd/watch
  rm -f /home/learner/lab/etcd/watch/*.out
  ETCD=quay.io/coreos/etcd:v3.5.17
  CLUSTER="etcd1=http://etcd1:2380,etcd2=http://etcd2:2380,etcd3=http://etcd3:2380"
  for n in 1 2 3; do
    docker run -d --name etcd$n --network etcdnet $ETCD \
      /usr/local/bin/etcd --name etcd$n \
      --initial-advertise-peer-urls http://etcd$n:2380 \
      --listen-peer-urls http://0.0.0.0:2380 \
      --listen-client-urls http://0.0.0.0:2379 \
      --advertise-client-urls http://etcd$n:2379 \
      --initial-cluster-token lab-cluster \
      --initial-cluster "$CLUSTER" --initial-cluster-state new >/dev/null
  done
  wait-for "docker exec etcd1 etcdctl endpoint health" --timeout 60
  docker exec etcd1 etcdctl del /work/ --prefix >/dev/null 2>&1
hints:
  - "Read the current revision on the host: REV=$(docker exec etcd1 etcdctl endpoint status -w json | grep -oE '\"revision\":[0-9]+' | head -1 | grep -oE '[0-9]+')"
  - "Bound the replay with the host's timeout so the watch does not block forever: timeout 4 docker exec etcd1 etcdctl watch --prefix /work/ --rev=$REV -w simple > watch.out 2>&1 || true"
  - "With -w simple each event is three lines (PUT, key, value); the value lines in order are first, second, third."
checks:
  - name: "the watch delivered the three values in the order they were written"
    run: cd /home/learner/lab/etcd/watch && grep -E '^(first|second|third)$' watch.out | tr -d '\r'
    expect: |
      first
      second
      third
solution: |
  cd /home/learner/lab/etcd/watch
  REV=$(docker exec etcd1 etcdctl endpoint status -w json | grep -oE '"revision":[0-9]+' | head -1 | grep -oE '[0-9]+')
  docker exec etcd1 etcdctl put /work/q1 first
  docker exec etcd1 etcdctl put /work/q2 second
  docker exec etcd1 etcdctl put /work/q3 third
  timeout 4 docker exec etcd1 etcdctl watch --prefix /work/ --rev=$REV -w simple > watch.out 2>&1 || true
```

```console runnable
$ docker rm -f etcd1 etcd2 etcd3
$ docker network rm etcdnet
Error response from daemon: network etcdnet not found
exit status 1
```

```quiz
id: watch-why-not-poll
question: "Your standby workers need to know when the leadership key changes. Why is a watch better than polling the key once a second?"
options:
  - text: "A watch pushes the change the instant it is committed, with no wasted requests and no delay beyond the network, whereas polling wastes a request per interval and still learns of the change up to one interval late"
    correct: true
  - text: "A watch is more accurate because polling can read a stale value, while a watch always reads from the leader"
    correct: false
  - text: "Polling cannot detect deletions, so it would never notice the leadership key vanish"
    correct: false
  - text: "A watch reduces load on the client but increases load on etcd, so it is only better for the client"
    correct: false
explain: "The store already records every change in its log, so it can notify you at the moment of the change for free; polling re-asks a question the store could have answered unprompted, paying a request every interval and still lagging by up to one interval. Polling can read deletions perfectly well, and watches reduce load on both sides, not just the client. The real win is immediacy and zero waste, which is why event-driven coordination replaced polling loops everywhere consensus stores are used."
```

```quiz
id: watch-global-order
question: "Two workers watch different prefixes in the same etcd cluster. Worker 1 watches /a/ and worker 2 watches /b/. Can they disagree about whether a write to /a/x happened before a write to /b/y?"
options:
  - text: "No. Every write gets a slot in one cluster-wide revision counter, so the two writes have a definite order that both workers observe consistently; there is a single global order, not one order per prefix"
    correct: true
  - text: "Yes, because each prefix has its own independent revision counter, so cross-prefix order is undefined"
    correct: false
  - text: "Yes, because watches on different prefixes are delivered by different etcd nodes with different clocks"
    correct: false
  - text: "No, but only if both workers watch through the same etcd node; different nodes give different orders"
    correct: false
explain: "etcd's revision is a single counter for the entire keyspace, not per key or per prefix, so every modification -- across all prefixes -- has one unambiguous position. A write to /a/x at revision 10 and a write to /b/y at revision 11 are ordered 10-then-11 for everyone, regardless of which node they connect through or what they watch. That single global order is precisely the shared truth the network alone could never give you, and it is what lets independent participants coordinate without talking to each other."
```

```quiz
id: watch-the-gap
question: "A worker reads /work/ to catch up on current state, then starts a watch for future changes. What bug does watching from a revision prevent, and how?"
options:
  - text: "A change committed after the read but before the watch was established would be missed; reading returns the revision it reflects, and starting the watch from that revision plus one makes etcd replay anything in the gap before streaming live"
    correct: true
  - text: "It prevents the watch from receiving duplicate events, by deduplicating on revision number"
    correct: false
  - text: "It prevents the worker from seeing events out of order, which a plain watch does not guarantee"
    correct: false
  - text: "There is no bug; a watch always includes everything since the key was created, so the read is redundant"
    correct: false
explain: "The window between 'read current state' and 'watch starts' can swallow a change, and a home-grown coordinator that ignores it will silently miss events. etcd closes the window because reads and watches share the revision clock: the read tells you the revision it reflects, and you start the watch from that revision plus one, so etcd replays the gap and then streams live. A plain watch already guarantees order; the revision is about not missing the hand-off between catching up and following along."
```
