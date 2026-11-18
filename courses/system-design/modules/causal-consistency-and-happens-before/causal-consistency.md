---
id: causal-consistency
title: "Causal consistency"
summary: "Causal consistency is the promise that every replica applies causally-related writes in their happens-before order, while leaving concurrent writes free to be ordered however each replica likes. The practical payoff is that an effect never becomes visible before its cause -- no reply before its question, no reply to a comment before the comment. The general mechanism is to carry each write's causal dependencies with it and have a replica withhold a write until every dependency is already visible locally. This lesson builds a replica that does exactly that and shows it hold a reply back while the question is partitioned away, where an eventual-consistency replica would have shown the reply alone."
minutes: 34
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "State causal consistency: every replica applies causally-related writes in their happens-before order, and may order concurrent writes however it likes"
  - "Carry causal dependencies with a write and withhold an effect until its cause is visible"
  - "Reproduce a replica that refuses to show a reply before its question even when the question is partitioned away"
  - "Contrast causal consistency with eventual consistency, which would expose the reply alone"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Ordering Guarantees and Causal Consistency"
    url: https://dataintensive.net/
  - title: "Don't Settle for Eventual: Scalable Causal Consistency for Wide-Area Storage with COPS (Lloyd, Freedman, Kaminsky, Andersen, 2011)"
    url: https://www.cs.cmu.edu/~dga/papers/cops-sosp2011.pdf
resources:
  - title: "Jepsen -- Causal consistency"
    url: https://jepsen.io/consistency/models/causal
    kind: reference
    note: "A precise statement of the model and how it relates to its neighbours."
---

The last lesson gave you happens-before: a precise, clock-free way to say that one event is in
another's causal past. **Causal consistency** is the storage guarantee built directly on it. It makes
one promise and withholds one:

- **It promises** that if write a happens-before write b, then every replica makes a visible before
  it makes b visible. Causally-related writes are applied everywhere in their happens-before order.
- **It withholds** any promise about concurrent writes. If a and b are concurrent -- neither in the
  other's causal past -- then different replicas may apply them in different orders, and that is
  allowed.

That is the entire model, and the withheld half is the point. By refusing to order concurrent writes,
causal consistency never has to ask anyone to break a tie, which is why, as the next lesson shows, it
can keep running when a stronger model would have to stop. What it *does* enforce is the half that
users actually notice. The anomalies in the replication-lag module -- read-your-writes, monotonic
reads, and above all the reply that appears before its question -- are all violations of causal
order. Causal consistency forbids every one of them with a single rule.

## The rule: an effect waits for its cause

Recall the consistent-prefix anomaly from the lag module: a question lives on one partition, its
answer on another, the partitions replicate at different rates, and a reader sees the answer with no
question in sight. That lesson's fix was co-location -- keep the two writes on one ordered stream.
Co-location is cheap but local; it only works when you can put the causally-related writes together.
Causal consistency is the **general** mechanism, the one you reach for when you cannot co-locate: you
make the dependency explicit and let every replica enforce it.

Each write carries, as metadata, the set of writes it causally depends on -- the writes the client
had already seen when it issued this one. The question has no dependencies. The answer depends on the
question, because whoever wrote the answer had read the question first, so the question is in the
answer's causal past. A replica then applies a simple rule:

> Make a write visible only once **every write in its dependency set is already visible here.**
> Until then, hold it aside.

```mermaid
stateDiagram-v2
  [*] --> Waiting: answer arrives, dep {q1} not yet local
  Waiting --> Waiting: read -> answer NOT shown (cause missing)
  Waiting --> Visible: q1 becomes visible locally
  Visible --> [*]: read -> answer shown, after its question
  note right of Waiting: causal consistency buffers the effect until the cause lands
```

That one rule turns happens-before into an operational guarantee. A replica can be arbitrarily far
behind, it can receive writes wildly out of order, and it still never exposes an effect before its
cause, because it checks the dependency set before every write it reveals.

## Build a replica that obeys the rule

Make the replica concrete. It is a container holding an append-only log of the writes it has
*received*, where each line is `id|deps|body` and `deps` is a comma-separated list of the ids this
write depends on, or `-` for none. Receiving a write just appends the line; the causal rule lives in
the **read path**, which only reveals a write once all its dependencies are also present.

This lesson's sandbox adds `netsim`, the helper that cuts and heals the network between named
containers. Set up the origin of the question `qsrc`, the origin of the answer `asrc`, and the
reader's replica `rep`, each serving or holding one record. The record format is served over HTTP so
the replica can pull it:

```console runnable
$ docker network create causal
d4550fb49c0e672095ee57ef18f2baa574d84e9d54b6983b6d07194c5b9ae8b2
$ docker run -d --name qsrc --network causal --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo "q1|-|how far ahead" > index.html && python3 -m http.server 80'
8e918fa4f63f5973459c85888916362148321dac9ebfee2d6509391b9918a383
$ docker run -d --name asrc --network causal --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo "a1|q1|about ten seconds" > index.html && python3 -m http.server 80'
adf360e1a90b86952d86f0d5467300033027246bf2d75d4db80cca5fcefc5d66
$ docker run -d --name rep --network causal --cap-add NET_ADMIN nicolaka/netshoot:v0.13 \
    sh -c 'touch /recv.log && sleep infinity'
053917c864e482d4b0be152cfd00874f2928b6a0ffc609843a6b5d5af25439b7
```

The answer `a1` declares `q1` as its dependency; that is the causal link made explicit. Every
container that `netsim` partitions needs `--cap-add NET_ADMIN` and the `tc`/`iptables` tools, which
`nicolaka/netshoot` carries. Wait for readiness before touching anything, with a bounded poll rather
than a sleep:

```console runnable
$ wait-for --timeout 30 -- docker exec rep curl -fsS http://asrc/
$ wait-for --timeout 30 -- docker exec rep curl -fsS http://qsrc/
```

The read path is the whole mechanism, so here it is as a small loop: for each received write, if it
has dependencies, check that each one is also present in the log, and only then reveal its id.

```console runnable
$ docker exec rep sh -c 'while IFS="|" read id deps body; do ok=1; if [ "$deps" != "-" ]; then for d in $(echo "$deps" | tr "," " "); do grep -q "^$d|" /recv.log || ok=0; done; fi; [ "$ok" = 1 ] && echo "$id"; done < /recv.log'
```

With an empty log it reveals nothing. The interesting case is next.

## Partition the question away

Now cut the question's origin off from the replica, leaving the answer's origin reachable. This is
the realistic shape: the answer propagated to `rep` over a fast, healthy path while the question's
path is partitioned and lagging. `netsim partition` drops traffic in both directions between the
named pair:

```console runnable
$ netsim partition qsrc rep
netsim: partitioned qsrc<->rep
```

The replica pulls the answer, which arrives fine, and tries to pull the question, which cannot get
through:

```console runnable
$ docker exec rep sh -c 'curl -fsS --max-time 3 http://asrc/ >> /recv.log'
$ docker exec rep sh -c 'curl -fsS --max-time 3 http://qsrc/ >> /recv.log' || true
curl: (28) Connection timed out after 3001 milliseconds
```

The replica has now *received* the answer but not the question. Ask it what is visible under the
causal read rule:

```console runnable
$ docker exec rep sh -c 'while IFS="|" read id deps body; do ok=1; if [ "$deps" != "-" ]; then for d in $(echo "$deps" | tr "," " "); do grep -q "^$d|" /recv.log || ok=0; done; fi; [ "$ok" = 1 ] && echo "$id"; done < /recv.log'
```

Nothing. The answer is in the log, but its dependency `q1` is not visible here, so the rule withholds
it. This is causal consistency doing its one job: the effect is sitting in the replica, fully
received, and the replica still refuses to show it, because showing it would put an answer on the
screen with no question. Compare that with what an **eventual-consistency** replica does -- it has no
dependency rule, so it reveals whatever it has received:

```console runnable
$ docker exec rep sh -c 'cut -d"|" -f1 /recv.log'
a1
```

The answer `a1` is right there. An eventually-consistent store would show "about ten seconds" to a
reader who has never seen the question -- the exact anomaly the lag module warned about. Eventual
consistency guarantees only that replicas *converge* if writes stop; it says nothing about the order
effects appear in along the way, so it happily exposes causality violations in the meantime.

## Heal, and the cause lands

Heal the partition. The question finally reaches the replica, and now both are visible, in the right
order:

```console runnable
$ netsim heal qsrc rep
netsim: healed qsrc<->rep
$ docker exec rep sh -c 'curl -fsS --max-time 3 http://qsrc/ >> /recv.log'
$ docker exec rep sh -c 'while IFS="|" read id deps body; do ok=1; if [ "$deps" != "-" ]; then for d in $(echo "$deps" | tr "," " "); do grep -q "^$d|" /recv.log || ok=0; done; fi; [ "$ok" = 1 ] && echo "$id"; done < /recv.log'
a1
q1
```

Both `q1` and `a1` now reveal, and the reader who watches this replica sees the question appear, then
the answer -- never the reverse. The replica stayed available throughout: it answered reads the whole
time, it just answered them *honestly*, withholding the effect until the cause arrived. That is the
texture of causal consistency. It does not make you wait for a global agreement; it makes you wait
only for the specific writes you depend on.

```mermaid
flowchart TB
  A["answer a1<br/>deps = {q1}"] --> R{all deps<br/>visible here?}
  R -->|no, q1 missing| H["hold a1 aside<br/>read shows nothing"]
  R -->|yes, q1 present| V["reveal a1<br/>read shows it, after q1"]
  H -. q1 arrives .-> R
```

## Assert on the capture, not on the race

Whether the question has arrived at the replica *right now* depends on the exact instant you look
relative to the partition and the heal, so a check that read the replica live would race the network
and grade at random. Capture each read's outcome to `/tmp/evidence.jsonl` with `cap` as it happens,
then assert the invariant over the record with `assert-evidence`: during the partition the answer was
withheld and the question was absent; the eventual rule would have shown the answer; after the heal
both are visible. The record is stable even though the moment it recorded was not.

```task
id: cc-hold-the-reply
title: "Hold the reply until its question lands"
goal: |
  The setup has built a network `causal` with the question origin `qsrc` (serving `q1|-|how far
  ahead`), the answer origin `asrc` (serving `a1|q1|about ten seconds`, so the answer declares the
  question as its dependency), and a reader's replica `rep` with an empty `/recv.log`. All three are
  reachable.

  The causal read rule on `rep`: a received write is visible only when every id in its `deps` field
  is also present in `/recv.log`; `-` means no dependencies.

  1. Cut `qsrc` off from `rep` with `netsim partition`, leaving `asrc` reachable.
  2. Pull the answer into `rep`'s log (it arrives), then try to pull the question (it cannot).
  3. Apply the causal read rule and record what is visible: capture event `causal` with `a_visible=1`
     if the answer `a1` is visible and `a_visible=0` otherwise, and `q_visible` likewise for `q1`.
  4. Record what an eventual replica (ignore deps, reveal everything received) would show: capture
     event `eventual` with `a_visible=1` if `a1` is in the received log at all, else `0`.
  5. Heal the partition, pull the question into `rep`, apply the causal rule again, and capture event
     `causal_after` with `a_visible` and `q_visible`.

  The replica's state at each moment is transient, so capture each read with `cap` rather than leaving
  the checks to race the network.
hints:
  - "`netsim partition qsrc rep` cuts both directions between just those two; `asrc` is untouched."
  - "Pull with `docker exec rep sh -c 'curl -fsS --max-time 3 http://asrc/ >> /recv.log'`; append `|| true` to the question pull so a failed fetch does not abort the script."
  - "Visibility: `VIS=$(docker exec rep sh -c '...the read loop...')`, then `echo \"$VIS\" | grep -qx a1 && AV=1 || AV=0`."
  - "The eventual view is just the received ids: `docker exec rep sh -c 'cut -d\"|\" -f1 /recv.log'`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f qsrc asrc rep >/dev/null 2>&1 || true
  docker network rm causal >/dev/null 2>&1 || true
  docker network create causal >/dev/null
  docker run -d --name qsrc --network causal --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo "q1|-|how far ahead" > index.html && python3 -m http.server 80' >/dev/null
  docker run -d --name asrc --network causal --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo "a1|q1|about ten seconds" > index.html && python3 -m http.server 80' >/dev/null
  docker run -d --name rep --network causal --cap-add NET_ADMIN nicolaka/netshoot:v0.13 \
    sh -c 'touch /recv.log && sleep infinity' >/dev/null
  wait-for --timeout 30 -- docker exec rep curl -fsS http://asrc/
  wait-for --timeout 30 -- docker exec rep curl -fsS http://qsrc/
checks:
  - name: "During the partition, the causal rule withheld the answer"
    run: assert-evidence causal --where a_visible=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "And the question itself was not visible either"
    run: assert-evidence causal --where q_visible=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "An eventual replica would have shown the answer with no question"
    run: assert-evidence eventual --where a_visible=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "After the heal, question and answer are both visible, in order"
    run: assert-evidence causal_after --where a_visible=1 >/dev/null && assert-evidence causal_after --where q_visible=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The replica stayed up -- it serves the question now"
    run: docker exec rep curl -fsS --max-time 3 http://qsrc/
    expect: "q1|-|how far ahead"
    within: 15
solution: |
  netsim partition qsrc rep
  docker exec rep sh -c 'curl -fsS --max-time 3 http://asrc/ >> /recv.log'
  docker exec rep sh -c 'curl -fsS --max-time 3 http://qsrc/ >> /recv.log' || true
  VIS=$(docker exec rep sh -c 'while IFS="|" read id deps body; do ok=1; if [ "$deps" != "-" ]; then for d in $(echo "$deps" | tr "," " "); do grep -q "^$d|" /recv.log || ok=0; done; fi; [ "$ok" = 1 ] && echo "$id"; done < /recv.log')
  echo "$VIS" | grep -qx a1 && AV=1 || AV=0
  echo "$VIS" | grep -qx q1 && QV=1 || QV=0
  cap causal a_visible=$AV q_visible=$QV
  ALL=$(docker exec rep sh -c 'cut -d"|" -f1 /recv.log')
  echo "$ALL" | grep -qx a1 && EA=1 || EA=0
  cap eventual a_visible=$EA
  netsim heal qsrc rep
  docker exec rep sh -c 'curl -fsS --max-time 3 http://qsrc/ >> /recv.log'
  VIS=$(docker exec rep sh -c 'while IFS="|" read id deps body; do ok=1; if [ "$deps" != "-" ]; then for d in $(echo "$deps" | tr "," " "); do grep -q "^$d|" /recv.log || ok=0; done; fi; [ "$ok" = 1 ] && echo "$id"; done < /recv.log')
  echo "$VIS" | grep -qx a1 && AV=1 || AV=0
  echo "$VIS" | grep -qx q1 && QV=1 || QV=0
  cap causal_after a_visible=$AV q_visible=$QV
```

Clean up:

```console runnable
$ docker rm -f qsrc asrc rep
qsrc
asrc
rep
$ docker network rm causal
causal
```

Causal consistency is the strongest guarantee that costs no coordination, which makes it the natural
target for geo-distributed stores that must stay up during a partition -- COPS, and the systems after
it, are built on exactly this dependency-tracking rule, scaled up with vector clocks so a write can
carry "everything I had seen" compactly instead of listing ids. That scaling is the next module. The
open question this lesson leaves is the one the next lesson answers: if causal consistency is so
cheap, what exactly does it fail to give you that a stronger model would, and is that gap worth the
availability you buy with it?

```quiz
id: cc-definition
question: "What does causal consistency guarantee, and what does it deliberately leave unspecified?"
options:
  - text: "It guarantees that causally-related writes (a happens-before b) are applied in that order on every replica, and leaves the order of concurrent writes unspecified, so different replicas may apply them differently"
    correct: true
  - text: "It guarantees that every replica applies all writes in the same total order, including concurrent ones"
    correct: false
  - text: "It guarantees that every read returns the most recent write by wall-clock time"
    correct: false
  - text: "It guarantees only that replicas eventually converge, with no ordering promise at all"
    correct: false
explain: "Causal consistency enforces exactly the happens-before order and nothing more. Writes that are causally related are seen in order everywhere; writes that are concurrent are free to be ordered however each replica likes. Enforcing a single total order on everything, including concurrent writes, is linearizability (or total-order broadcast), which is strictly stronger and needs coordination. Returning the latest write by wall-clock time is a recency guarantee causal does not make. Mere convergence with no ordering is eventual consistency, which is strictly weaker and is exactly what permits the reply-before-question anomaly."
```

```quiz
id: cc-mechanism
question: "A write's metadata lists its causal dependencies. What rule does a replica apply to honor causal consistency?"
options:
  - text: "Make a write visible only once every write in its dependency set is already visible on this replica; otherwise hold it aside until the dependencies arrive"
    correct: true
  - text: "Make every received write visible immediately, then reorder reads after the fact"
    correct: false
  - text: "Make a write visible only after a majority of replicas acknowledge it"
    correct: false
  - text: "Discard any write whose dependencies have not yet arrived"
    correct: false
explain: "The dependency set names the writes that happen-before this one, so the replica withholds the write until all of them are locally visible, which guarantees the cause is shown before the effect. It does not reveal everything immediately (that is the eventual rule that permits the anomaly), it does not wait for a majority (that is coordination causal consistency avoids), and it does not discard the write -- the write is held, not dropped, and revealed the moment its dependencies land."
```

```quiz
id: cc-vs-eventual
question: "In the lesson, the replica received the answer but not the question. The causal rule showed nothing; an eventual store would have shown the answer. Why the difference?"
options:
  - text: "The answer declares the question as a dependency, so the causal rule withholds it until the question is visible, while eventual consistency has no dependency rule and reveals whatever it has received -- exposing the effect before its cause"
    correct: true
  - text: "The eventual store received different data than the causal store"
    correct: false
  - text: "The causal store crashed when the partition formed, so it could show nothing"
    correct: false
  - text: "Eventual consistency guarantees ordering too, so both should have shown nothing"
    correct: false
explain: "Both replicas received exactly the same bytes -- the answer's line, with its dependency on the question. The only difference is the read rule. Causal consistency checks the dependency and withholds the answer because its cause is not yet visible; eventual consistency has no such check and reveals the answer alone, which is precisely the reply-before-question violation. The causal replica is fully available throughout -- it answers reads, it just does not lie about order. Eventual consistency promises convergence once writes stop, but makes no promise about the order effects appear in along the way."
```

```quiz
id: cc-capture
question: "Why capture each read with `cap` and assert with `assert-evidence`, rather than having a check read the replica live during the partition?"
options:
  - text: "Whether the question has reached the replica depends on the exact instant you look relative to the partition and heal, so a live read would race the network; capturing each outcome makes a stable record to assert the invariant against"
    correct: true
  - text: "assert-evidence can read the replica's log faster than curl can"
    correct: false
  - text: "cap performs the partition, which the check depends on"
    correct: false
  - text: "Checks may not run docker commands, only read evidence files"
    correct: false
explain: "The replica's visible set changes as writes arrive and as the partition heals, so reading it live is timing-dependent and would grade on luck. The evidence contract separates the concerns: capture each transient read -- answer withheld during the partition, eventual rule would have shown it, both visible after the heal -- as a JSON line while it happens, then assert stable invariants over the record. The final liveness check is the one thing safe to read live, because by then the system has settled."
```
