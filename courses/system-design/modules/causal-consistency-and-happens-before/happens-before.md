---
id: happens-before
title: "Happens-before"
summary: "Without a trustworthy clock, you cannot order two events by when they occurred, but you can often say that one event could have caused the other. Lamport's happens-before relation captures exactly that: event a happens-before event b if a is earlier in the same process, or a sent a message that b received, or there is a chain of such links between them. Events that no such chain connects are concurrent -- neither could have influenced the other. This lesson builds the relation over a concrete run of three processes, computes its transitive closure with a small script, and reads off which pairs are causal and which are concurrent, so the rest of the part has a precise word for the order that actually matters."
minutes: 28
objectives:
  - "Define the three rules of the happens-before relation: program order, message order, and transitivity"
  - "Compute the transitive closure of a set of events and read off which pairs are ordered"
  - "Tell a causal pair (one happens-before the other) from a concurrent pair (neither does)"
  - "Explain why happens-before is a partial order, not a total one, and what that costs"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Ordering Guarantees"
    url: https://dataintensive.net/
  - title: "Time, Clocks, and the Ordering of Events in a Distributed System (Lamport, 1978)"
    url: https://lamport.azurewebsites.net/pubs/time-clocks.pdf
resources:
  - title: "Jepsen -- Consistency models"
    url: https://jepsen.io/consistency
    kind: reference
    note: "Where causal consistency sits relative to the stronger and weaker models this part builds."
---

The clock lessons in the previous part left you with bad news: wall-clock time is not a reliable way
to order events across machines, because clocks drift, jump, and disagree, and the skew between two
nodes can easily be larger than the gap between two events you care about. So "which happened first"
is often unanswerable. The surprising good news is that you usually do not need the answer to that
question. What you actually need to know is narrower and far more useful: **could a have caused b?**
And that one you *can* decide, without any clock at all, from nothing but the messages the system
already sends.

This is Lamport's **happens-before** relation, written `a -> b` and read "a happens-before b". It is
the backbone of the entire part. Causal consistency, vector clocks, consistent snapshots and
total-order broadcast are all built on top of it, so it is worth getting exactly right before
anything is built.

## The three rules

An **event** is anything that happens at one process at one point: a local computation, the sending
of a message, or the receipt of one. The happens-before relation over events is defined by three
rules, and only these three.

1. **Program order.** If a and b happen at the same process and a comes before b in that process's
   own sequence, then `a -> b`. A single process does its work in order, so its own events are
   totally ordered among themselves.
2. **Message order.** If a is the sending of a message and b is the receipt of that same message,
   then `a -> b`. A message cannot be received before it is sent -- that is the one cross-process
   fact every system agrees on, because it is causality itself.
3. **Transitivity.** If `a -> b` and `b -> c`, then `a -> c`. Causality chains: if a could influence
   b and b could influence c, then a could influence c, possibly through b.

That is the whole definition. Notice what is *not* in it: no clocks, no timestamps, no notion of
"the same instant". Happens-before is built entirely from program order and message passing, which
is exactly why it survives in a system where clocks cannot be trusted.

The relation answers the causal question precisely. If `a -> b`, then a is in b's *causal past* --
there is a chain of local steps and messages by which a's effect could have reached b, so a might
have caused b. If no chain connects them in either direction, the two events are **concurrent**,
written `a || b`: neither is in the other's causal past, so neither could have influenced the other.
Concurrent does not mean "at the same time" on any clock. It means causally independent. Two events
a year apart are concurrent if no message ever carried word of one to the neighbourhood of the other.

## A concrete run

Here is a run of three processes, A, B and C, each doing a few steps and exchanging three messages.
Program order runs down each lane; the arrows are the messages.

```mermaid
sequenceDiagram
  participant A
  participant B
  participant C
  Note over A: a1 (send m1)
  A->>B: m1
  Note over B: b1 (send m2)
  B->>C: m2
  Note over A: a2 (local)
  Note over B: b2 (receive m1)
  Note over C: c1 (send m3)
  C->>A: m3
  Note over C: c2 (receive m2)
  Note over B: b3 (local)
  Note over A: a3 (receive m3)
```

The events, in each process's own program order, are: A does `a1, a2, a3`; B does `b1, b2, b3`; C
does `c1, c2`. The messages give three cross-process links: `a1 -> b2` (m1), `b1 -> c2` (m2), and
`c1 -> a3` (m3). Those eight direct links -- five from program order, three from messages -- are
everything the three rules give you before transitivity:

```mermaid
flowchart LR
  a1 --> a2 --> a3
  b1 --> b2 --> b3
  c1 --> c2
  a1 -. m1 .-> b2
  b1 -. m2 .-> c2
  c1 -. m3 .-> a3
```

Now apply transitivity, which is where the real structure appears. `a1 -> a2 -> a3` gives `a1 -> a3`.
`a1 -> b2 -> b3` gives `a1 -> b3`. `c1 -> a3` is direct. Follow every chain to its end and you get the
full relation. Some pairs are ordered; many are not. `a1` and `c2`, for instance, are concurrent:
there is no path from `a1` to `c2` (A's messages reach B, and B's reach C, but the m1 chain dead-ends
at `b3`), and none from `c2` back to `a1`. Neither event is in the other's causal past, so the system
is free to apply them in either order and nothing about causality is violated.

## Compute it instead of eyeballing it

For eight events you can trace the chains by hand. For a real trace with thousands you cannot, and
guessing is how causality bugs get shipped. The happens-before relation is just the **transitive
closure** of the direct-link graph, so compute it. Write the eight direct links as an edge list:

```console runnable
$ mkdir -p ~/lab/hb && cd ~/lab/hb
$ printf 'a1\ta2\na2\ta3\nb1\tb2\nb2\tb3\nc1\tc2\na1\tb2\nb1\tc2\nc1\ta3\n' > edges.tsv
$ cat edges.tsv
a1	a2
a2	a3
b1	b2
b2	b3
c1	c2
a1	b2
b1	c2
c1	a3
```

A few lines of `awk` compute the closure. It reads the edges into a reachability table `R`, then runs
the Floyd-Warshall closure -- for every possible intermediate node `k`, if you can reach `k` from `i`
and reach `j` from `k`, then you can reach `j` from `i`:

```console runnable
$ awk -F'\t' '
>   { R[$1 SUBSEP $2]=1; N[$1]=1; N[$2]=1 }
>   END {
>     for (k in N) for (i in N) if (R[i SUBSEP k]) for (j in N) if (R[k SUBSEP j]) R[i SUBSEP j]=1
>     for (p in R) if (R[p]) { split(p, a, SUBSEP); print a[1] "->" a[2] }
>   }' edges.tsv | sort > hb.txt
$ cat hb.txt
a1->a1
a1->a2
a1->a3
a1->b1
a1->b2
a1->b3
a1->c1
a1->c2
a2->a1
a2->a2
a2->a3
a2->b1
a2->b2
a2->b3
a2->c1
a2->c2
a3->a1
a3->a2
a3->a3
a3->b1
a3->b2
a3->b3
a3->c1
a3->c2
b1->a1
b1->a2
b1->a3
b1->b1
b1->b2
b1->b3
b1->c1
b1->c2
b2->a1
b2->a2
b2->a3
b2->b1
b2->b2
b2->b3
b2->c1
b2->c2
b3->a1
b3->a2
b3->a3
b3->b1
b3->b2
b3->b3
b3->c1
b3->c2
c1->a1
c1->a2
c1->a3
c1->b1
c1->b2
c1->b3
c1->c1
c1->c2
c2->a1
c2->a2
c2->a3
c2->b1
c2->b2
c2->b3
c2->c1
c2->c2
```

The resulting `hb.txt` holds every ordered pair -- every `a -> b` the three rules imply. There are
eleven of them. Any pair of distinct events *not* in that file, in either direction, is concurrent.
That is the mechanical test for concurrency: `a || b` exactly when neither `a->b` nor `b->a` appears
in the closure.

```console runnable
$ grep -qx 'a1->b3' hb.txt && echo 'a1 happens-before b3 (causal)'
a1 happens-before b3 (causal)
$ { grep -qx 'a1->c2' hb.txt || grep -qx 'c2->a1' hb.txt; } || echo 'a1 and c2 are concurrent'
```

## Why it is a partial order, and what that costs

Happens-before is a **partial order**: it is irreflexive (no event happens-before itself in a system
without time loops), transitive (rule 3), and therefore antisymmetric, but it is *not total* --
plenty of pairs are related in neither direction. That incompleteness is not a defect of the
definition; it is a true fact about the world. When two events are concurrent, there genuinely is no
fact of the matter about which came first, because no information flowed between them for any order to
be built on.

```mermaid
flowchart TB
  subgraph Partial order
    X["a1 -> b2 -> b3<br/>a chain: ordered"]
    Y["a1 ?? c2<br/>no chain either way: concurrent"]
  end
  X --> Z["causality is decided"]
  Y --> W["any order is allowed;<br/>the system must pick one<br/>or keep both"]
```

This is the hinge the whole part turns on. A system that wants a single, total order of all events --
a linearizable one -- has to invent an order for the concurrent pairs that happens-before leaves
unordered, and inventing it requires coordination: someone has to be asked, over the network, to
break the tie, and under a partition that someone may be unreachable. A system that settles for
respecting only happens-before can leave concurrent events unordered, let different replicas apply
them in different orders, and keep working with no coordination at all. The gap between "respect
causality" and "agree on everything" is precisely the gap between the cheap, always-available world
and the expensive, sometimes-unavailable one, and the next two lessons live in it.

```task
id: hb-closure-and-concurrency
title: "Build the relation, then read off a concurrent pair"
goal: |
  Work in `/home/learner/lab/causal/happens-before`. The setup has written `edges.tsv`, the eight
  direct links of the run from this lesson (five program-order links and three message links), one
  `from<TAB>to` pair per line.

  Compute the full happens-before relation and answer three questions about it. Write three files:

  1. `hb.txt`: every ordered pair in the transitive closure, one per line as `from->to`, sorted. This
     is happens-before itself.
  2. `causal.txt`: one line, `yes` if `a1 -> b3` holds (they are a causal pair) and `no` otherwise.
  3. `concurrent.txt`: one line, `yes` if `a1` and `c2` are concurrent -- neither `a1->c2` nor
     `c2->a1` is in the closure -- and `no` otherwise.

  Do not hand-type the closure; compute it from `edges.tsv` so it would still be right for a larger
  run.
folder: /home/learner/lab/causal/happens-before
setup: |
  mkdir -p /home/learner/lab/causal/happens-before
  rm -f /home/learner/lab/causal/happens-before/hb.txt /home/learner/lab/causal/happens-before/causal.txt /home/learner/lab/causal/happens-before/concurrent.txt
  printf 'a1\ta2\na2\ta3\nb1\tb2\nb2\tb3\nc1\tc2\na1\tb2\nb1\tc2\nc1\ta3\n' > /home/learner/lab/causal/happens-before/edges.tsv
hints:
  - "The relation is the transitive closure of the edge list; Floyd-Warshall over the set of nodes computes it in a few lines of awk."
  - "Print each closure pair as `from->to` and `sort` it so the file order is fixed."
  - "A pair is concurrent exactly when neither direction appears in hb.txt; `grep -qx` tests for an exact line."
checks:
  - name: "hb.txt is the full closure: eleven ordered pairs"
    run: cd /home/learner/lab/causal/happens-before && test -s hb.txt && wc -l < hb.txt | tr -d ' '
    expect: "11"
  - name: "The closure includes the transitive pair a1->b3"
    run: cd /home/learner/lab/causal/happens-before && grep -qx 'a1->b3' hb.txt && echo CONFIRMED
    expect: CONFIRMED
  - name: "It does not invent an order between concurrent events"
    run: cd /home/learner/lab/causal/happens-before && { grep -qx 'a1->c2' hb.txt || grep -qx 'c2->a1' hb.txt; } && echo FOUND || echo CONFIRMED
    expect: CONFIRMED
  - name: "a1 and b3 are reported causal"
    run: cd /home/learner/lab/causal/happens-before && test -s causal.txt && cat causal.txt
    expect: "yes"
  - name: "a1 and c2 are reported concurrent"
    run: cd /home/learner/lab/causal/happens-before && test -s concurrent.txt && cat concurrent.txt
    expect: "yes"
solution: |
  cd /home/learner/lab/causal/happens-before
  awk -F'\t' '
    { R[$1 SUBSEP $2]=1; N[$1]=1; N[$2]=1 }
    END {
      for (k in N) for (i in N) if (R[i SUBSEP k]) for (j in N) if (R[k SUBSEP j]) R[i SUBSEP j]=1
      for (p in R) if (R[p]) { split(p, a, SUBSEP); print a[1] "->" a[2] }
    }' edges.tsv | sort > hb.txt
  grep -qx 'a1->b3' hb.txt && echo yes > causal.txt || echo no > causal.txt
  { grep -qx 'a1->c2' hb.txt || grep -qx 'c2->a1' hb.txt; } && echo no > concurrent.txt || echo yes > concurrent.txt
```

Everything in this part starts from being able to say, exactly and without a clock, whether one event
is in another's causal past -- and now you can compute it.

```quiz
id: hb-definition
question: "Which three facts, and only these, establish that event a happens-before event b?"
options:
  - text: "a is earlier than b in the same process; or a sent a message that b received; or there is a chain of those links from a to b (transitivity)"
    correct: true
  - text: "a has a smaller wall-clock timestamp than b on a synchronized network"
    correct: false
  - text: "a and b ran on the same machine, so the CPU ordered them"
    correct: false
  - text: "a finished executing before b started, measured by a monotonic clock"
    correct: false
explain: "Happens-before is defined by program order within a process, send-before-receive across processes, and transitive closure of those two. It deliberately uses no clock, which is what lets it survive in a system where clocks drift and disagree. Wall-clock timestamps cannot define it because skew can exceed the gap between events, and 'same machine' or monotonic duration are neither necessary (messages cross machines) nor sufficient (two unrelated local events can be concurrent in the causal sense only across processes, but the point stands that the relation is about information flow, not elapsed time)."
```

```quiz
id: hb-concurrent
question: "Two events are concurrent (a || b). What does that mean?"
options:
  - text: "Neither is in the other's causal past -- no chain of program-order and message links connects them in either direction -- so neither could have influenced the other"
    correct: true
  - text: "They happened at exactly the same instant on a shared clock"
    correct: false
  - text: "They happened on different machines"
    correct: false
  - text: "They are a bug: a correct system never has concurrent events"
    correct: false
explain: "Concurrent means causally independent, not simultaneous. Two events can be a year apart in real time and still be concurrent if no message ever carried the effect of one toward the other. It is also not about which machines ran them. And it is not a defect: concurrency is the normal, expected state of most pairs of events in a distributed system, and the freedom to order concurrent events however you like is exactly what makes causal systems cheap to run."
```

```quiz
id: hb-closure
question: "You have the direct links of a run (program order plus one edge per message). How do you get the full happens-before relation, and how do you then test whether two events are concurrent?"
options:
  - text: "Take the transitive closure of the direct-link graph; a pair is concurrent exactly when neither a->b nor b->a appears in that closure"
    correct: true
  - text: "Sort all events by timestamp; adjacent events are concurrent"
    correct: false
  - text: "Count the messages between them; zero messages means ordered, one or more means concurrent"
    correct: false
  - text: "The direct links are already the full relation; no closure is needed"
    correct: false
explain: "Happens-before is the transitive closure of program order and message order, so you compute reachability over the direct-link graph (Floyd-Warshall or any closure works). Once you have every ordered pair, concurrency is the complement: two distinct events are concurrent precisely when the closure orders them in neither direction. The direct links alone are not enough -- a1 -> b3 only shows up after following a1 -> b2 -> b3 -- which is why the closure step is the whole point."
```

```quiz
id: hb-partial
question: "Happens-before is a partial order, not a total one. Why does that incompleteness matter for system design?"
options:
  - text: "Concurrent pairs are genuinely unordered, so a system wanting one total order must invent an order for them, and inventing it needs coordination that a partition can block -- while a system that only respects happens-before needs no such coordination"
    correct: true
  - text: "It does not matter; a partial order can always be completed to a total order for free"
    correct: false
  - text: "It means the relation is unreliable and should be replaced by timestamps"
    correct: false
  - text: "It only matters within a single process, where events must be totally ordered"
    correct: false
explain: "The unordered pairs are the design fault line. A total order (linearizability) must break every concurrent tie, and breaking ties means asking someone over the network, which a partition can prevent -- so a totally-ordered system must sometimes refuse service. A causally-ordered system can leave concurrent events unordered and let replicas disagree about them, so it never has to coordinate and never has to refuse. Completing a partial order to a total one is cheap on paper but expensive in a distributed system precisely because the completion is the coordination."
```
