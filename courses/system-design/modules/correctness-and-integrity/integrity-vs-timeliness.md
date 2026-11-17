---
id: integrity-vs-timeliness
title: "Integrity vs timeliness"
summary: "The word consistency hides two different promises, and a data system earns one of them far more cheaply than the other. Timeliness is the promise that a read reflects recent writes; integrity is the promise that the data is not corrupt, that nothing was lost, duplicated, or derived wrong. The crucial asymmetry is that a timeliness violation heals on its own as the system catches up, while an integrity violation is permanent and tends to compound. This lesson separates the two cleanly, shows that eventual consistency is exactly a bounded timeliness relaxation that keeps integrity intact, and reproduces both failures on a tiny derived view so you can watch one fix itself and the other refuse to."
minutes: 28
objectives:
  - "Define timeliness as reads reflecting recent writes, and integrity as the absence of corruption, loss, duplication, or wrong derivation"
  - "Explain the asymmetry: a timeliness violation is temporary and self-healing, an integrity violation is permanent and compounds"
  - "Place eventual consistency and most availability trade-offs as relaxations of timeliness that preserve integrity"
  - "Say which property is negotiable for a given system, from a ledger to a leaderboard, and why"
  - "Reproduce a lagging-then-healing view and a duplicated record that stays wrong, and assert each outcome on captured evidence"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Future of Data Systems"
    url: https://dataintensive.net/
  - title: "Life beyond Distributed Transactions (Helland, 2007)"
    url: https://ics.uci.edu/~cs223/papers/cidr07p15.pdf
resources:
  - title: "Immutability Changes Everything (Helland, 2015)"
    url: https://cacm.acm.org/research/immutability-changes-everything/
    kind: reference
    note: "Why an append-only, immutable record of facts makes integrity cheap to keep and easy to audit."
---

The word **consistency** is overloaded to the point of being useless in an argument. The C in ACID,
the C that CAP trades away, the consistency of an eventually-consistent store, and the consistency a
replica promises are four different things, and people talking past each other about availability are
usually using two of them at once. The way out, which comes from the final part of DDIA, is to throw
the word away and talk about two separate promises underneath it. A data system can keep one of them
and bend the other, and knowing which is which is most of what it means to design for correctness.

The first promise is **timeliness**: a read reflects recent writes. If you deposit money and then
check your balance, timeliness is the guarantee that the new balance is there, not the old one. A
system with perfect timeliness is linearizable; a system with weak timeliness lets you read a value
that was true a moment ago but has since been overwritten. Staleness is a timeliness problem, and it
is the one most people mean when they say a system is "inconsistent."

The second promise is **integrity**: the data is not corrupt. Nothing was lost, nothing was
duplicated, no derived value contradicts the facts it was computed from, no record is garbled. A
system with perfect integrity never loses a committed write, never applies the same event twice,
never shows a total that does not equal the sum of its parts. Integrity is not about whether a read
is fresh; it is about whether the data is *true at all*.

These sound similar and are not, and the entire lesson rests on one asymmetry between them.

## The asymmetry that decides everything

A timeliness violation is **temporary**. If a replica is three seconds behind, the worst that
happens is you read a three-second-old value, and if you wait, or read again, the replica catches up
and the staleness is gone. Nobody has to do anything; the system heals itself by the ordinary act of
continuing to apply writes. Staleness has a half-life.

An integrity violation is **permanent**. If a bug duplicated an event and your balance is now one
dollar too high, waiting does not fix it. Applying more events does not fix it. The error is baked
into the state, and every value derived from that state inherits it. Worse, it compounds: the wrong
balance earns the wrong interest, the wrong total feeds the wrong report, the corrupt row joins to
ten others. An integrity violation does not have a half-life; it has descendants.

```mermaid
flowchart TB
  subgraph T["Timeliness violation (stale read)"]
    T1["view is behind source"] --> T2["apply pending writes"]
    T2 --> T3["view == source: healed"]
  end
  subgraph I["Integrity violation (duplicated event)"]
    I1["view holds a phantom record"] --> I2["apply more writes"]
    I2 --> I3["phantom is still there: compounds"]
  end
```

This is why, when you are forced to give something up, you give up timeliness. Serving a slightly
stale read under a network partition is a sound engineering choice; the staleness ends when the
partition does. Serving a *wrong* value is never a sound choice, because the wrongness does not end.
Helland's way of saying this is that an error in integrity is unrecoverable without human
intervention, while a lag is recovered by the machine. You can always buy availability with
staleness. You can never buy it with corruption.

## Eventual consistency is a timeliness relaxation

Read the asymmetry back onto the models you already know and they line up. **Eventual consistency**
is precisely the promise "we relax timeliness -- reads may be stale -- but we keep integrity: every
replica will converge on the same correct value." It is not a promise to be *sometimes wrong*; it is
a promise to be *temporarily behind* and then right. A conflict-free replicated data type that merges
concurrent updates is an integrity-preserving design under weak timeliness: the merge is defined so
that no update is lost and the result does not depend on arrival order. The whole point of the
machinery is to bend timeliness as far as it will go without letting integrity bend at all.

The same reading explains why exactly-once semantics are an integrity property, not a timeliness one.
"Exactly once" does not mean fast; it means no duplicate effect and no lost effect. A stream pipeline
can be minutes behind and still be exactly-once, because exactly-once is about *how many times* an
effect happened, which is integrity, not *when you can see it*, which is timeliness.

```mermaid
stateDiagram-v2
  [*] --> Fresh
  Fresh --> Stale: a write lands elsewhere
  Stale --> Fresh: replication catches up
  note right of Stale
    timeliness bends here
    integrity is untouched
  end note
  Fresh --> Corrupt: a bug duplicates/loses data
  Corrupt --> Corrupt: more writes, still wrong
  note right of Corrupt
    integrity is broken
    no amount of catching up heals it
  end note
```

## Which one is negotiable, and where

Because timeliness is recoverable and integrity is not, the design question for any system is: *how
much staleness can this tolerate, and how much corruption?* The second number is almost always zero.

A **bank ledger** is the clean case. Integrity is non-negotiable: money must not appear, vanish, or
be counted twice, ever. Timeliness is surprisingly loose -- a transfer that shows up in the
destination account a few seconds, even a few minutes, late is completely normal, which is why banks
run happily on asynchronous, eventually-consistent settlement between systems. They spend enormous
effort on reconciliation (an integrity check) and almost none on sub-second freshness.

A **leaderboard or an analytics dashboard** is the mirror image. Timeliness is the product -- a
dashboard that is an hour stale is useless, a leaderboard that lags is a bad game -- but a single
double-counted event is a rounding error nobody will ever notice. Here you would gladly trade a
little integrity for a lot of freshness, approximating counts with a sketch rather than waiting for
an exact aggregate.

Most systems sit between these, and the skill is naming the two tolerances separately instead of
arguing about "consistency." Once you have, the architecture usually falls out: tight integrity with
loose timeliness points at asynchronous replication plus auditing; tight timeliness with loose
integrity points at approximation and caching.

```quiz
id: ivt-definitions
question: "A replica is 4 seconds behind the leader, so a client reads a value that was overwritten 4 seconds ago. Which promise is being bent, and what fixes it?"
options:
  - text: "Timeliness is bent; nothing needs to be done -- the replica heals itself as it applies the pending writes"
    correct: true
  - text: "Integrity is bent; an operator must run a repair job to remove the corruption"
    correct: false
  - text: "Both are bent equally, and only a full restore from backup fixes either"
    correct: false
  - text: "Neither is bent, because a replica is allowed to serve any value it likes"
    correct: false
explain: "A stale read is a timeliness violation: the data is correct, just not current. It is temporary and self-healing -- the replica catches up by applying the writes it is behind on, and the staleness disappears with no intervention. That is the defining difference from an integrity violation, which stays wrong no matter how many more writes you apply. Naming it as timeliness tells you the right response is often to wait, or to read your own writes from the leader, not to run a repair."
```

## Watch one heal and the other refuse to

Set the asymmetry up and watch it. The experiment keeps a source log of events and a derived view
that is supposed to equal it. First we make the view lag and then let it catch up; then we corrupt
it with a duplicate and see that catching up does nothing.

Build the source log of five distinct events:

```console runnable
$ mkdir -p ~/lab/integrity/vt && cd ~/lab/integrity/vt
$ printf 'e1\ne2\ne3\ne4\ne5\n' > src.log
$ wc -l < src.log
5
```

A lagging view is just a view that has applied only some of the events. Apply three of five, and the
view is behind the source -- a timeliness violation, and nothing more:

```console runnable
$ head -n 3 src.log > applied.log
$ echo "view=$(wc -l < applied.log) source=$(wc -l < src.log)"
view=3 source=5
```

Let it catch up by applying the rest, and the gap closes on its own:

```console runnable
$ cp src.log applied.log
$ echo "view=$(wc -l < applied.log) source=$(wc -l < src.log)"
view=5 source=5
```

Now the other failure. Build the view by applying every event but one of them twice -- an
at-least-once delivery with no deduplication, the single most common way integrity breaks. The view
now has a record that corresponds to no distinct event:

```console runnable
$ cp src.log derived.log
$ head -n 1 src.log >> derived.log
$ echo "derived=$(wc -l < derived.log) distinct=$(sort -u src.log | wc -l)"
derived=6 distinct=5
```

There is nothing more to apply -- the source has five events and the view has already seen all of
them. "Catching up" is a no-op, and the phantom record stays. The timeliness mechanism cannot touch
an integrity error:

```console runnable
$ echo "derived=$(wc -l < derived.log) distinct=$(sort -u src.log | wc -l)"
derived=6 distinct=5
```

The practice task reproduces both and captures each outcome, so the grader asserts the invariant --
the lag healed, the corruption did not -- rather than racing the moment.

```task
id: ivt-heal-and-persist
title: "One heals, the other does not"
goal: |
  Work in `/home/learner/lab/integrity/vt`. The setup has written `src.log`, a source of five
  distinct events (`e1`..`e5`). You will produce a derived view and record what happens to it under
  two different faults, capturing each outcome as evidence.

  Do these in order, capturing with `cap` as you go:

  1. Make a lagging view: apply only the first three events of `src.log` into `applied.log`. Compare
     its line count to the source. If the view is behind the source, capture event `lag_observed`
     with `ok=1` (otherwise `ok=0`).
  2. Let it catch up: copy the whole source into `applied.log`. If the view now equals the source,
     capture `timeliness_healed` with `ok=1` (otherwise `ok=0`).
  3. Corrupt a fresh view with a duplicate: copy `src.log` into `derived.log`, then append the first
     event of `src.log` again. Compare the derived line count to the number of *distinct* events. If
     they differ, capture `integrity_broken` with `ok=1`.
  4. Try to heal it the same way timeliness heals -- there is nothing left to apply, so just
     re-measure. If the derived count still differs from the distinct count, capture
     `integrity_persists` with `ok=1`.

  The counts are exact, but capture them as evidence so the checks assert the invariant rather than
  re-deriving the numbers.
folder: /home/learner/lab/integrity/vt
setup: |
  mkdir -p /home/learner/lab/integrity/vt
  rm -f /home/learner/lab/integrity/vt/*.log
  : > /tmp/evidence.jsonl
  printf 'e1\ne2\ne3\ne4\ne5\n' > /home/learner/lab/integrity/vt/src.log
hints:
  - "`wc -l < file` prints just the number, so `view=$(wc -l < applied.log)` is safe in a numeric test."
  - "`sort -u src.log | wc -l` is the number of distinct events; the duplicated view has one more line than that."
  - "`[ \"$a\" -lt \"$b\" ] && cap lag_observed ok=1 || cap lag_observed ok=0` records whichever actually happened."
  - "`cap <event> k=v` appends one JSON line to /tmp/evidence.jsonl; `assert-evidence <event> --where k=v` reads it back."
checks:
  - name: "a stale read was observed while the view lagged"
    run: assert-evidence lag_observed --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the lag healed on its own once the writes were applied"
    run: assert-evidence timeliness_healed --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the duplicate broke integrity"
    run: assert-evidence integrity_broken --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the integrity error stayed wrong -- catching up did not heal it"
    run: assert-evidence integrity_persists --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  cd /home/learner/lab/integrity/vt
  # 1. a lagging view
  head -n 3 src.log > applied.log
  view=$(wc -l < applied.log); src=$(wc -l < src.log)
  [ "$view" -lt "$src" ] && cap lag_observed ok=1 || cap lag_observed ok=0
  # 2. it heals by catching up
  cp src.log applied.log
  view=$(wc -l < applied.log)
  [ "$view" -eq "$src" ] && cap timeliness_healed ok=1 || cap timeliness_healed ok=0
  # 3. a duplicate breaks integrity
  cp src.log derived.log
  head -n 1 src.log >> derived.log
  derived=$(wc -l < derived.log); distinct=$(sort -u src.log | wc -l)
  [ "$derived" -ne "$distinct" ] && cap integrity_broken ok=1 || cap integrity_broken ok=0
  # 4. there is nothing to catch up on, and the phantom stays
  derived=$(wc -l < derived.log)
  [ "$derived" -ne "$distinct" ] && cap integrity_persists ok=1 || cap integrity_persists ok=0
```

Clean up:

```console runnable
$ cd ~/lab/integrity/vt && rm -f src.log applied.log derived.log
```

The habit to take from this is to refuse the word consistency in a design conversation and ask the
two questions underneath it: how stale can a read be, and how corrupt can the data be? The first
answer is a number you can often make large to buy availability and simplicity. The second answer is
almost always zero, and that zero is what the rest of this module is about -- how to argue for it end
to end, and how to catch it when something slips.

```quiz
id: ivt-eventual
question: "A teammate says 'eventual consistency means the system is sometimes wrong, so we can't use it for anything that matters.' What is the precise correction?"
options:
  - text: "Eventual consistency relaxes timeliness, not integrity: reads may be temporarily stale but every replica converges on the same correct value, so it is fine for data that can tolerate staleness but not corruption"
    correct: true
  - text: "Eventual consistency guarantees fresh reads but may lose writes, so it trades integrity for timeliness"
    correct: false
  - text: "Eventual consistency means each replica permanently holds a different value, so it is never safe"
    correct: false
  - text: "There is no difference; eventual consistency and strong consistency give the same guarantees with different latency"
    correct: false
explain: "The common misreading treats 'eventual' as 'sometimes wrong.' In fact it is a bounded timeliness relaxation: reads can lag, but the system is designed so no write is lost or duplicated and all replicas converge on the same value. Integrity is preserved; only freshness is traded. That is exactly why it suits a ledger's cross-system settlement -- which tolerates minutes of lag but zero lost money -- and why CRDTs and exactly-once pipelines, both eventually consistent, are still integrity-preserving by construction."
```

```quiz
id: ivt-which-negotiable
question: "You are designing a real-time game leaderboard. Which tolerance should you set loose, and why is that the opposite choice from a bank ledger?"
options:
  - text: "Loosen integrity (approximate counts are fine) and keep timeliness tight, because a stale leaderboard is useless while a single miscounted event is invisible -- the exact reverse of a ledger, where a late transfer is fine but miscounted money never is"
    correct: true
  - text: "Loosen timeliness and keep integrity tight, exactly as a bank does, because all systems rank the two the same way"
    correct: false
  - text: "Keep both tight, since a leaderboard is a financial-grade system"
    correct: false
  - text: "Loosen both, because games have no correctness requirements at all"
    correct: false
explain: "The value of a leaderboard is freshness, so timeliness is the product and must stay tight; a double-counted point among millions is noise, so integrity can be approximate (a sketch, a probabilistic counter). A ledger inverts both: a transfer settling a few minutes late is routine, but money appearing, vanishing, or being counted twice is catastrophic, so integrity is absolute and timeliness is loose. The design lesson is that the two tolerances are independent knobs, and naming them separately -- instead of arguing about 'consistency' -- is what tells you which architecture fits."
```
