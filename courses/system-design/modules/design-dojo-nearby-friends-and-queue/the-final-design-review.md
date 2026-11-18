---
id: the-final-design-review
title: "The final design review"
summary: "The course ends where a system design interview ends: you present one thing you built as a design under constraints, and you defend every claim with a measurement. This lesson is the method, not a new system. It shows how a credible design review is structured -- requirements, a back-of-the-envelope budget, the design the numbers force, and then the two or three claims that actually matter, each carrying the run that backs it. The discipline is a single rule the whole course has been teaching: no claim without a measurement. You close by taking the message queue and producing a review whose every claim is backed by captured evidence, and asserting the one invariant a review must satisfy -- nothing asserted that was not measured."
minutes: 30
objectives:
  - "Structure a design review as requirements, a budget, the design the numbers force, and the claims that matter"
  - "State a design under its constraints: the budget, the latency target, and the failure it must survive"
  - "Attach a measurement to every claim, so the defense is a run and not a drawing"
  - "Produce a review of the message queue whose claims are each backed by captured evidence"
  - "Assert the invariant a review must satisfy: no claim is left unbacked by a measurement"
sources:
  - title: "System Design Interview, vol 1 -- A Framework for System Design Interviews (Chapter 3)"
    url: https://bytebytego.com/courses/system-design-interview/a-framework-for-system-design-interviews
  - title: "System Design Interview, vol 2 -- Alex Xu and Sahn Lam"
    url: https://bytebytego.com/courses/system-design-interview
resources:
  - title: "Designing Data-Intensive Applications, 2nd ed"
    url: https://dataintensive.net/
    kind: book
  - title: "Site Reliability Engineering -- Service Level Objectives"
    url: https://sre.google/sre-book/service-level-objectives/
    kind: guide
---

Every capstone in this part ended by surviving something you could measure. The final review is where
that habit becomes a way of presenting. A system design interview, stripped of the folklore, is a
request to do one thing: take a problem, turn it into numbers, let the numbers pick a design, and then
defend the design against pushback. The candidates who do well are not the ones with the prettiest
diagram. They are the ones who, when an interviewer says "will that scale?" or "what happens when a
node dies?", answer with an arithmetic they did out loud or a result they can point to, not with a
louder restatement of the diagram.

This lesson teaches no new system. It is the method the whole course has been pushing toward, stated
plainly and then enforced in code. The method is four moves and one rule.

```mermaid
flowchart TB
  RQ["1. requirements<br/>what it does, what must hold"] --> BG["2. budget<br/>back-of-the-envelope numbers"]
  BG --> DS["3. design<br/>the shape the numbers force"]
  DS --> CL["4. claims<br/>the 2-3 that actually matter"]
  CL --> RULE{"the rule:<br/>every claim carries a measurement"}
  RULE -->|backed| OK["a credible review"]
  RULE -->|a claim with no run| NO["a drawing you are defending by assertion"]
```

## The four moves

**Requirements.** Say what the thing does in one or two sentences, and name the one hard property
hiding inside it. For the URL shortener it was "a short code, unique forever." For the queue it was "no
loss and ordering." The hard property is what the rest of the review is about; everything else is
plumbing. State functional requirements (what it does) and non-functional ones (how fast, how
available, how consistent) separately, because the non-functional ones are what the budget sizes and
the claims defend.

**Budget.** Numbers before boxes. Write QPS, read QPS, storage, key space, growth over the horizon --
whichever apply -- worked from a stated load and a stated ratio. The budget is not decoration; it is
what forces the design. Seven characters for the shortener code came from the ten-year key space, not
from taste. The move that scores in an interview is deriving each number from an earlier one, so that
every box in the design has an arithmetic behind it.

**Design.** Draw the shape the budget forces, and say which earlier number forced each piece. Reads
dominating a hundred to one is why a cache fronts the store. Storage in the terabytes is why the store
is sharded. A durability promise is why there is a replica. If you cannot name the number behind a box,
you guessed the box, and an interviewer will find it.

**Claims.** Pick the two or three properties that actually decide whether the design is good, and state
them as things that are either true or false under load. "It stays up when a shard dies." "It does not
lose a message when the leader dies." "It holds the update rate." Not "it is scalable" -- that is not a
claim, it is a mood. A claim is something you could be wrong about, which is exactly why it needs a
measurement.

## The one rule: no claim without a measurement

Here is the line that separates this course from a slide deck: **every claim carries a measurement, or
it is not a claim, it is a hope.** This is the whole reason the capstones were graded by building and
not by drawing. "It stays up when a shard dies" is backed by the graceful-shard-down drill that killed
a shard and asserted that reads to the survivors all served. "It does not lose a message when the
leader dies" is backed by the queue failover you just ran. "It holds the update rate" is backed by the
timed ingest on the geospatial index. A review is credible exactly to the degree that each claim points
at a run.

```mermaid
flowchart LR
  subgraph review["a defensible design review"]
    C1["claim: ordering per key"] --> M1["measure: seqs increasing after failover"]
    C2["claim: no loss on node death"] --> M2["measure: all messages present after kill"]
    C3["claim: load spreads"] --> M3["measure: no partition holds everything"]
  end
  M1 --> E["captured evidence"]
  M2 --> E
  M3 --> E
```

The anti-pattern is the beautiful architecture diagram defended by assertion: boxes and arrows, a
confident voice, and not one number or run behind any of it. It survives a friendly audience and
collapses the instant someone asks "how do you know?" The fix is not a better diagram. It is to walk in
with the measurements already taken, so that "how do you know" has an answer that is a result, not an
opinion.

## The review, enforced

Talk is checkable. In the practice you produce a review of the message queue in which each claim is
paired with a measurement, and the one invariant a review must satisfy is asserted directly: every
claim is backed, and nothing is asserted that was not measured. You run three real measurements on a
fresh queue -- ordering holds per key, nothing is lost, and the load spreads across partitions -- and
record for each claim whether its measurement backed it. The checks then assert the review-level
invariant: no unbacked claim exists, and all three claims are backed. That is a design review you
cannot fake, because the passing condition is the measurements themselves.

```task
id: xdr-backed-review
title: "Present the queue as a design whose every claim is measured"
goal: |
  The setup has built a docker network `review` and a Redis container `qc`, empty. You are presenting
  the distributed message queue as a design under constraints, and the rule is that every claim carries
  a measurement.

  First build the evidence. Produce thirty messages: for each `seq` in 0..5, and each `key` in
  `alice`, `bob`, `carol`, `dave`, `erin`, route the key to a partition with `h = cksum(key) mod 3`
  and append `"<key>:<seq>"` to the list `part<h>` on `qc` with `RPUSH`.

  Then run three measurements and record each as the event `claim` with a field `backed`:

  1. `ordering`: for every key, read its partition, keep that key's messages, and confirm its sequence
     numbers come out strictly increasing (0,1,2,3,4,5). Capture `claim name=ordering backed=1` if it
     holds for all five keys, else `backed=0`.
  2. `delivery`: confirm all thirty messages are present -- the three partitions' lengths sum to 30.
     Capture `claim name=delivery backed=1` if so, else `backed=0`.
  3. `partitioning`: confirm the load spread -- no single partition holds all thirty (the largest
     partition has fewer than 30). Capture `claim name=partitioning backed=1` if so, else `backed=0`.

  The checks assert the invariant a review must satisfy: no claim is left unbacked, and all three are
  backed by their measurement.
folder: /home/learner/lab/dojo/review
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f qc >/dev/null 2>&1 || true
  docker network rm review >/dev/null 2>&1 || true
  docker network create review >/dev/null
  docker run -d --name qc --network review redis:7-alpine >/dev/null
  mkdir -p /home/learner/lab/dojo/review
  wait-for --timeout 30 -- docker exec qc redis-cli PING
hints:
  - "Partition of a key: h=$(( $(printf '%s' \"$key\" | cksum | cut -d' ' -f1) % 3 )); append with docker exec qc redis-cli RPUSH part$h \"$key:$seq\"."
  - "Ordering per key: docker exec qc redis-cli LRANGE part$h 0 -1 | grep \"^$key:\" | cut -d: -f2 | paste -sd' ' - should equal '0 1 2 3 4 5' for each key."
  - "Delivery: sum LLEN of part0, part1, part2 and test it equals 30. Partitioning: the max of the three LLENs must be less than 30."
  - "Record each result with cap claim name=<name> backed=1 (or backed=0); the checks read it back with assert-evidence."
checks:
  - name: "no claim was left unbacked by a measurement"
    run: assert-evidence claim --where backed=0 --count 0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "all three claims are backed"
    run: assert-evidence claim --where backed=1 --min 3 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the ordering claim specifically is backed"
    run: assert-evidence claim --where name=ordering --min 1 >/dev/null && assert-evidence claim --where backed=0 --count 0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the evidence rests on real messages -- all thirty are in the queue"
    run: t=0; for p in 0 1 2; do n=$(docker exec qc redis-cli LLEN part$p); t=$((t+n)); done; echo $t
    expect: "30"
solution: |
  for seq in 0 1 2 3 4 5; do
    for key in alice bob carol dave erin; do
      h=$(( $(printf '%s' "$key" | cksum | cut -d' ' -f1) % 3 ))
      docker exec qc redis-cli RPUSH part$h "$key:$seq" >/dev/null
    done
  done
  ord=1
  for key in alice bob carol dave erin; do
    h=$(( $(printf '%s' "$key" | cksum | cut -d' ' -f1) % 3 ))
    got=$(docker exec qc redis-cli LRANGE part$h 0 -1 | grep "^$key:" | cut -d: -f2 | paste -sd' ' -)
    [ "$got" = "0 1 2 3 4 5" ] || ord=0
  done
  cap claim name=ordering backed=$ord
  total=0; max=0
  for p in 0 1 2; do
    n=$(docker exec qc redis-cli LLEN part$p)
    total=$((total+n))
    [ "$n" -gt "$max" ] && max=$n
  done
  if [ "$total" = "30" ]; then cap claim name=delivery backed=1; else cap claim name=delivery backed=0; fi
  if [ "$max" -lt 30 ]; then cap claim name=partitioning backed=1; else cap claim name=partitioning backed=0; fi
```

Clean up:

```console runnable
$ docker rm -f qc
$ docker network rm review
Error response from daemon: network review not found
exit status 1
```

That is the end of the course, and it is the same move the first lesson of the first part was quietly
setting up. A distributed system is the one where failure is partial and no node sees the whole truth,
so you cannot reason about it from a diagram -- you have to run it, break it, and read what actually
happened. Every part since built one more piece you could measure that way: a log you could replay, a
quorum you could partition, a cache you could overrun, a limiter you could trip, a leader you could
kill. The final review is just the discipline of refusing to claim anything about such a system that
you have not watched it do. Walk into the interview with the measurements taken, and "how do you know?"
stops being the question that unravels you and becomes the question you were waiting for.

```quiz
id: dr-claim-vs-mood
question: "Which of these is a claim a design review can defend, as opposed to a mood?"
options:
  - text: "'When the leader dies, no acknowledged message is lost' -- it is either true or false under a leader kill, so a measurement can back it"
    correct: true
  - text: "'The system is highly scalable' -- a summary judgment that names no property you could test"
    correct: false
  - text: "'We use a modern, cloud-native architecture' -- a description of the tools, not a property of the behavior"
    correct: false
  - text: "'The design follows best practices' -- an appeal to authority with nothing to measure"
    correct: false
explain: "A claim is something you could be wrong about, which is exactly what makes it checkable: 'no acknowledged message is lost when the leader dies' is falsified by a single lost message, so you can kill the leader and measure it. 'Scalable', 'cloud-native', 'best practices' name no testable property -- there is no run that could prove them wrong, which means there is no run that could back them. A review is credible to the degree its claims are falsifiable and each carries the measurement that tried to falsify it and failed."
```

```quiz
id: dr-budget-forces
question: "In the review method, what is the role of the back-of-the-envelope budget?"
options:
  - text: "It forces the design: each number (write QPS, read QPS, storage, key space) picks a piece of the architecture, so every box can be justified by an earlier number rather than by taste"
    correct: true
  - text: "It is a formality to show arithmetic skill; the real design is chosen independently of the numbers"
    correct: false
  - text: "It sets the project timeline and team size"
    correct: false
  - text: "It is only needed for storage-heavy systems; latency-sensitive designs skip it"
    correct: false
explain: "The budget is the thing that turns a design from a guess into a derivation. A 100-to-1 read ratio is why a cache fronts the store; terabytes of storage is why the store is sharded; a ten-year key space of 365 billion is why the code is seven characters, not six. When an interviewer pushes on any box, the answer is the number that forced it. A design whose boxes are not traceable to budget numbers is a drawing, and the pushback that asks 'why that and not something else' has no answer but taste."
```

```quiz
id: dr-no-claim-without-measurement
question: "The lab asserts that no `claim` event has `backed=0` and that at least three have `backed=1`. Why is that the right invariant for a design review?"
options:
  - text: "It encodes the one rule of the course -- every claim carries a measurement -- so the review passes only if each stated claim was actually run and backed, and fails the moment a claim is asserted without a measurement behind it"
    correct: true
  - text: "It checks that the queue has exactly three partitions, which is the real property under test"
    correct: false
  - text: "It measures latency, which is the only thing a review should assert"
    correct: false
  - text: "It is an arbitrary threshold; any two of the three assertions would do"
    correct: false
explain: "The invariant is the method made mechanical. backed=0 count 0 means no claim was left as a bare assertion -- every claim ran its measurement. backed=1 min 3 means the claims that matter were each genuinely backed, not quietly dropped. Together they are 'nothing claimed that was not measured', which is the entire thesis of grading a design by building rather than drawing. A review that cannot pass this invariant is defending boxes by confidence, which is exactly the failure mode the course was built to break you of."
```

```mistakes
- mistake: "Opening a design review with the architecture diagram"
  fix: "Open with requirements and a budget. The diagram is the shape the numbers force, so it comes after them -- draw it only once each box can be traced to a write QPS, a storage figure or a key-space count. A diagram presented before the numbers is a guess you will have to defend by taste."
- mistake: "Stating 'it is scalable' or 'it is highly available' as a claim"
  fix: "Those are moods, not claims -- they name no property you could be wrong about, so no measurement can back them. State a falsifiable claim instead: 'reads to surviving shards all serve when one shard dies', 'no acknowledged message is lost on a leader kill'. A claim you could disprove is a claim you can defend with the run that failed to disprove it."
- mistake: "Defending a claim by restating it more confidently when challenged"
  fix: "'How do you know?' is answered with a measurement, not volume. Walk in having already killed the shard, dropped the leader, and timed the index, so the answer to every challenge is a result you can point at. A claim with no run behind it does not survive a serious reviewer, however confidently it is repeated."
- mistake: "Measuring the easy thing instead of the thing that decides the design"
  fix: "A green health check or a fast single request proves little. Measure the property that actually matters: the fan-out multiplier for nearby friends, the survival of acknowledged messages for the queue, the reads that keep serving for the sharded store. Pick the two or three claims the design lives or dies on, and put a measurement behind each of those."
```
