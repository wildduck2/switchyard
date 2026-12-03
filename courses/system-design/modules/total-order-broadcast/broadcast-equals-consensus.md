---
id: broadcast-equals-consensus
title: "Broadcast equals consensus"
summary: "Total-order broadcast and consensus look like different problems -- one orders a stream of messages, the other agrees on a single value -- but they are the same problem in two shapes, and this lesson proves it by building each from the other. Consensus from broadcast: broadcast your proposal, and let the first message delivered be the decision. Broadcast from consensus: run one consensus instance per log position. Because they are equivalent, the FLP impossibility and the need for a failure detector apply to both, which is why no shared log can be built in a purely asynchronous system that tolerates a crash."
minutes: 32
objectives:
  - "State the consensus problem by its four properties: validity, integrity (uniform) agreement, and termination"
  - "Build consensus from total-order broadcast by taking the first delivered message as the decision"
  - "Build total-order broadcast from consensus by running one consensus instance per log position"
  - "Conclude that the two are equivalent, so each is exactly as hard as the other"
  - "Explain why FLP impossibility and the need for a failure detector carry over to both"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Chapter 10)"
    url: https://dataintensive.net/
  - title: "Unreliable Failure Detectors for Reliable Distributed Systems (Chandra, Toueg, 1996)"
    url: https://dl.acm.org/doi/10.1145/226643.226647
resources:
  - title: "Impossibility of Distributed Consensus with One Faulty Process (Fischer, Lynch, Paterson, 1985)"
    url: https://groups.csail.mit.edu/tds/papers/Lynch/jacm85.pdf
    kind: reference
  - title: "In Search of an Understandable Consensus Algorithm (Raft, Ongaro, Ousterhout, 2014)"
    url: https://raft.github.io/raft.pdf
    kind: reference
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

The previous lesson defined total-order broadcast and left you with a question: how hard is it to
build? This lesson answers it exactly. Total-order broadcast is precisely as hard as **consensus** --
not a bit harder, not a bit easier -- because you can build either one out of the other. That
equivalence is one of the most useful facts in distributed systems, because it lets you transfer
everything you know about one problem to the other. Every impossibility result, every algorithm,
every lower bound for consensus applies to the shared log, and vice versa.

We will state consensus precisely, then reduce in both directions: consensus from broadcast, and
broadcast from consensus. A reduction is just a construction that uses one as a black box to
implement the other. Two reductions, one in each direction, is what "equivalent" means.

## What consensus asks for

Consensus is the problem of getting a group of nodes to **agree on a single value**. Each node starts
by proposing a value (its own candidate), and the protocol must have every node *decide* on one
value, subject to four properties:

- **Validity.** The value decided was proposed by some node. The protocol cannot invent a value out
  of nothing; if everyone proposed the same thing, that thing is what gets decided.
- **Integrity.** A node decides at most once. Once it has decided, it does not change its mind.
- **Agreement.** No two nodes decide differently. (The strong form, **uniform agreement**, requires
  this even of nodes that later crash, so a node cannot decide one value and then fail after telling
  someone.)
- **Termination.** Every node that does not crash eventually decides. This is the liveness property;
  the other three are safety.

Those four are the entire specification. "Elect a leader" is consensus on who the leader is. "Should
this transaction commit?" is consensus on commit-or-abort. "Which node holds the lock?" is consensus
on the holder. The single-value form looks almost too small to be interesting, and the trick of this
lesson is to show it is exactly as expressive as an ordered log.

## Consensus from broadcast: the first delivered message wins

Start with the easier direction. Suppose you already have total-order broadcast. How do you decide a
single value?

The construction is almost insultingly simple: **every node broadcasts its proposed value, and every
node takes the first message it delivers as the decision.** That is the whole algorithm.

Walk through why it satisfies all four properties. Total-order broadcast guarantees every node
delivers messages in the same order, so every node sees the *same first message* -- that gives
**agreement** for free. The first message was some node's proposal, so the decided value was proposed,
which is **validity**. Each node decides exactly when it delivers that first message and never
revisits it, which is **integrity**. And if the broadcast is reliable, every surviving node
eventually delivers that first message, so every surviving node decides, which is **termination**.

```mermaid
sequenceDiagram
  participant A as node A
  participant B as node B
  participant C as node C
  participant TOB as total-order broadcast
  A->>TOB: propose "apple"
  B->>TOB: propose "banana"
  C->>TOB: propose "cherry"
  Note over TOB: the one agreed order happens to be banana, apple, cherry
  TOB->>A: deliver "banana" (first)
  TOB->>B: deliver "banana" (first)
  TOB->>C: deliver "banana" (first)
  Note over A,C: all three decide "banana" -- the first delivered message
```

The agreed order could have been anything -- the point is that whatever it is, the *first* element of
it is the same on every node, and that single shared fact is the decision. Let us build it and prove
the properties hold no matter what order the broadcast chooses.

```rust
//! Consensus built on total-order broadcast: decide = first delivered message.

pub type NodeId = u64;

#[derive(Clone, Debug, PartialEq)]
pub struct Proposal {
    pub from: NodeId,
    pub value: String,
}

/// A total-order broadcast channel, taken as given. Its one job is to expose
/// a single agreed sequence that every node reads identically. (Building that
/// sequence is the consensus problem -- which is the point of this lesson.)
#[derive(Default)]
pub struct Tob {
    order: Vec<Proposal>,
}

impl Tob {
    pub fn new() -> Self {
        Tob { order: Vec::new() }
    }
    /// Broadcast a proposal = append it to the single agreed order.
    pub fn broadcast(&mut self, p: Proposal) {
        self.order.push(p);
    }
    /// What every node delivers, in the one global order.
    pub fn delivered(&self) -> &[Proposal] {
        &self.order
    }
}

/// Every node runs this on the delivered sequence and decides the first
/// message. Because the sequence is identical on every node, the decision is
/// identical on every node.
pub fn decide(delivered: &[Proposal]) -> Option<&Proposal> {
    delivered.first()
}
```

The test proposes three different values, lets the broadcast pick *any* order, and checks that
`decide` returns the same proposal for every node and that it was one that was actually proposed.

```console runnable
$ mkdir -p ~/lab/tob/consensus/src && cd ~/lab/tob/consensus
$ cat > Cargo.toml <<'EOF'
[package]
name = "tobcons"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
pub type NodeId = u64;

#[derive(Clone, Debug, PartialEq)]
pub struct Proposal {
    pub from: NodeId,
    pub value: String,
}

#[derive(Default)]
pub struct Tob {
    order: Vec<Proposal>,
}

impl Tob {
    pub fn new() -> Self { Tob { order: Vec::new() } }
    pub fn broadcast(&mut self, p: Proposal) { self.order.push(p); }
    pub fn delivered(&self) -> &[Proposal] { &self.order }
}

pub fn decide(delivered: &[Proposal]) -> Option<&Proposal> {
    delivered.first()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn prop(from: NodeId, value: &str) -> Proposal {
        Proposal { from, value: value.to_string() }
    }

    #[test]
    fn everyone_decides_the_first_delivered_value() {
        let mut tob = Tob::new();
        tob.broadcast(prop(2, "banana"));
        tob.broadcast(prop(1, "apple"));
        tob.broadcast(prop(3, "cherry"));
        // Each node reads the SAME delivered sequence, so each sees the same
        // first element. We model three nodes by decoding the one order thrice.
        let seq = tob.delivered();
        let a = decide(seq).unwrap();
        let b = decide(seq).unwrap();
        let c = decide(seq).unwrap();
        assert_eq!(a, b);            // agreement
        assert_eq!(b, c);            // agreement
        assert_eq!(a.value, "banana");
    }

    #[test]
    fn decision_was_proposed_validity() {
        let proposed = ["apple", "banana", "cherry"];
        let mut tob = Tob::new();
        tob.broadcast(prop(3, "cherry"));
        tob.broadcast(prop(1, "apple"));
        tob.broadcast(prop(2, "banana"));
        let d = decide(tob.delivered()).unwrap();
        assert!(proposed.contains(&d.value.as_str())); // validity
        assert_eq!(d.value, "cherry");                 // whatever came first
    }
}
EOF
$ cargo test -q

running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

Both tests pass for any order the broadcast chooses, because the argument never depended on the order
being a particular one -- only on it being the *same* one for everybody. That is exactly what
total-order broadcast provides, and it is the only thing the construction needs.

## Broadcast from consensus: one decision per position

Now the other direction. Suppose you have consensus -- the ability to agree on one value -- and you
want a total-order broadcast, an agreed infinite log. The construction: **run a separate consensus
instance for each position in the log.** Instance 0 decides what message sits at position 0, instance
1 decides position 1, and so on. To broadcast a message, a node proposes it in the next undecided
instance; if that instance decides a *different* message (because someone else proposed first), the
node simply tries again in the following instance.

```mermaid
flowchart TB
  M["node wants to broadcast m"] --> I["propose m in the next<br/>undecided slot, say slot k"]
  I --> D{"consensus for slot k<br/>decides..."}
  D -->|m| OK["m is now at position k<br/>on every node"]
  D -->|some other m'| RETRY["m' takes slot k;<br/>retry m in slot k+1"]
  RETRY --> I
  OK --> LOG["the log: slot0, slot1, slot2, ... grows by one agreed decision per position"]
```

Because every node runs the same sequence of consensus instances and each instance has the agreement
property, every node ends up with the same value at every position -- which is exactly totally
ordered delivery. Each instance decides at most one value (integrity) and that value was proposed by
someone (validity), so the log contains only real messages and never two different messages at the
same position. This is not a toy: it is the actual structure of multi-Paxos and of Raft, where the
replicated log is a run of per-slot agreements, with an elected leader as the optimization that lets
one node propose uncontested so most slots decide in a single round trip.

Here is the construction in code. We model "consensus for a slot" as a function that, given the
proposals contending for that slot, returns the one agreed value -- for a single slot, deciding the
first proposal is a valid consensus, which is why this mirrors the other direction so closely.

```console runnable
$ cd ~/lab/tob/consensus
$ cat >> src/lib.rs <<'EOF'

/// Total-order broadcast from per-slot consensus. `slot_decisions[k]` is the
/// value agreed by the consensus instance for position k. Assembling them in
/// order yields the one agreed log every node delivers.
pub fn log_from_slots(slot_decisions: &[Proposal]) -> Vec<String> {
    slot_decisions.iter().map(|p| p.value.clone()).collect()
}

#[cfg(test)]
mod reduction_tests {
    use super::*;

    fn prop(from: NodeId, value: &str) -> Proposal {
        Proposal { from, value: value.to_string() }
    }

    /// One consensus instance per slot. Each node that runs the same instances
    /// gets the same decided value per slot, so the assembled logs are equal.
    #[test]
    fn per_slot_consensus_builds_one_agreed_log() {
        // The agreed decisions, slot by slot -- the output of three consensus
        // instances. Agreement means every node sees these same decisions.
        let decided = vec![prop(1, "set x=1"), prop(2, "add 10"), prop(1, "mul 2")];
        let node_a = log_from_slots(&decided);
        let node_b = log_from_slots(&decided);
        assert_eq!(node_a, node_b);                       // totally ordered delivery
        assert_eq!(node_a, vec!["set x=1", "add 10", "mul 2"]);
    }
}
EOF
$ cargo test -q

running 3 tests
...
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

Two reductions, both passing: consensus out of broadcast, and broadcast out of consensus. Neither
reduction smuggled in anything the other problem does not already provide. So the two problems are
**equivalent** -- any algorithm or hardness result for one transfers to the other.

## What the equivalence buys you, and what it costs

The equivalence is a gift when you are building. It means you never have to solve "shared log" and
"agree on a value" as two separate research problems: solve consensus once -- with Raft, say -- and
you have both, because the log is a run of consensus instances and any single decision is just the
first message on the log. Every system in the next two parts of the course leans on this; a Raft
cluster is sold as a replicated log and used as a consensus box interchangeably, and now you know why
that is allowed.

The equivalence is also a warning, and this is the part worth carrying forward. Consensus has a
famous impossibility result -- **FLP**, after Fischer, Lynch, and Paterson -- which proves that in a
purely asynchronous system (no bound on message delay, no usable clocks) there is **no deterministic
algorithm that solves consensus if even a single node may crash.** The reason, in one line, is the
one you met in the partial-failure lesson: you cannot distinguish a crashed node from a slow one, so a
protocol can always be forced to either wait forever or decide too early.

Because total-order broadcast is equivalent to consensus, **FLP applies to it too.** You cannot build
a correct shared log in a purely asynchronous, crash-prone system either. Real systems escape FLP not
by cheating the proof but by weakening its assumptions: they assume **partial synchrony** (the network
is usually timely, occasionally not) and use timeouts as a **failure detector** -- the tunable guess
from the partial-failure lesson. With a failure detector that is eventually accurate, consensus (and
therefore the log) becomes solvable, at the cost that the *liveness* property (termination) is the one
that bends: during a bad patch the system may be unable to make progress, but it never decides
*wrongly*. Safety is preserved, liveness is sacrificed. That trade is CAP wearing work clothes, and it
is why a consensus system refuses writes during a partition rather than risk disagreeing.

```quiz
id: bec-consensus-properties
question: "Which set of properties specifies the consensus problem?"
options:
  - text: "Validity (decided value was proposed), integrity (decide at most once), agreement (no two nodes decide differently), and termination (every non-crashed node eventually decides)"
    correct: true
  - text: "Durability, atomicity, isolation, and consistency"
    correct: false
  - text: "Low latency, high availability, partition tolerance, and strong consistency"
    correct: false
  - text: "Every node proposes a value and the average of the proposals is decided"
    correct: false
explain: "Consensus is defined by validity, integrity, agreement, and termination. Validity forbids inventing a value; integrity forbids changing your mind; agreement forbids two nodes deciding differently (uniform agreement extends this even to nodes that later crash); termination is the liveness requirement that survivors eventually decide. Averaging violates validity -- the average may be a value nobody proposed -- and the ACID properties describe a transaction, not agreement."
```

```quiz
id: bec-consensus-from-tob
question: "You have total-order broadcast and want to decide a single value. Why does 'everyone broadcasts their proposal and takes the first delivered message as the decision' satisfy agreement and validity?"
options:
  - text: "Total order means every node delivers the same first message, so all decide the same value (agreement), and that first message was some node's proposal, so the value was proposed (validity)"
    correct: true
  - text: "Because the broadcast sorts the proposals alphabetically, so everyone picks the smallest"
    correct: false
  - text: "Because only one node is allowed to broadcast, so there is only one possible decision"
    correct: false
  - text: "Because each node picks its own first message, and the network guarantees they match by luck"
    correct: false
explain: "The construction leans on exactly one property of total-order broadcast: every node delivers messages in the same order, so the first delivered message is identical everywhere. That shared first message is the decision, which gives agreement. It was broadcast by some node as its proposal, which gives validity. The order the broadcast chose is irrelevant -- it only matters that it is the same order for everyone."
```

```quiz
id: bec-tob-from-consensus
question: "How do you build total-order broadcast out of a consensus primitive?"
options:
  - text: "Run one consensus instance per log position; instance k decides the message at position k, and a node whose proposal loses a slot retries in the next one"
    correct: true
  - text: "Run consensus once to elect a leader, who then sends messages over plain TCP in whatever order it likes"
    correct: false
  - text: "Have every node broadcast and sort the messages by the node id of the sender"
    correct: false
  - text: "You cannot; consensus is strictly weaker than total-order broadcast"
    correct: false
explain: "A shared log is a sequence of positions, and consensus can agree on one value, so run one consensus instance per position: instance 0 fixes position 0, instance 1 fixes position 1, and so on. Agreement per instance means every node gets the same value at every position, which is totally ordered delivery. A node whose message loses a slot (someone else's was decided) retries in the next. This is the structure of multi-Paxos and Raft, with a leader as the optimization that makes most slots decide in one round trip. The two problems are therefore equivalent, not one weaker than the other."
```

```quiz
id: bec-flp
question: "Total-order broadcast is equivalent to consensus, and consensus is subject to the FLP impossibility. What does that imply, and how do real systems cope?"
options:
  - text: "No deterministic shared log exists in a purely asynchronous, crash-prone system; real systems assume partial synchrony and use timeouts as a failure detector, sacrificing liveness (progress may stall) but never safety (they never decide wrongly)"
    correct: true
  - text: "FLP applies only to consensus, not to the log, because the log is built differently"
    correct: false
  - text: "It means consensus is impossible in practice, so all real systems give up on agreement"
    correct: false
  - text: "Real systems defeat FLP by using faster networks, which make message delay bounded"
    correct: false
explain: "Equivalence transfers FLP to the log: in a purely asynchronous system where a node may crash, no deterministic algorithm can guarantee both safety and termination, because a crashed node is indistinguishable from a slow one. Real systems do not break the proof; they weaken its assumption of pure asynchrony by assuming partial synchrony and using timeouts as an eventually-accurate failure detector. The property that bends is liveness -- during a bad network patch the system may fail to make progress -- while safety is always preserved. A faster network reduces how often this bites but never makes delay provably bounded, so it does not defeat the proof."
```

```mistakes
- mistake: "Thinking total-order broadcast is a lighter primitive you can add on top of a message queue without solving consensus"
  fix: "It is equivalent to consensus: you can build each from the other. Providing a genuine global order over concurrent messages is exactly the hard part, and it is no easier than agreeing on a single value. A plain queue gives you FIFO per producer, not total order."
- mistake: "Believing a faster network makes consensus (and the log) always-available"
  fix: "FLP is about the asynchronous model, not about raw speed. A faster network makes stalls rarer but never bounds delay provably, so a slow node is still indistinguishable from a dead one. Systems escape FLP by assuming partial synchrony and accepting that liveness can stall, not by buying faster hardware."
- mistake: "Expecting a consensus or shared-log system to keep accepting writes on the minority side of a partition"
  fix: "To preserve agreement it must not decide on the minority side, so it stalls there rather than risk two nodes deciding differently. This is the deliberate choice to sacrifice liveness for safety that FLP forces, and it is why such systems look unavailable during a partition instead of inconsistent."
- mistake: "Using consensus for every single operation when most are independent"
  fix: "Consensus (and the log it builds) is expensive -- at least one round trip to a majority, and a stall when the network misbehaves. Route only the operations that genuinely need a global order through it, and keep independent operations off the critical path. The equivalence tells you the cost is unavoidable for anything that truly needs agreement, which is a reason to need it less often."
```

## Practice

```task
id: xbec-first-delivered-decides
title: "Decide by the first delivered message"
goal: |
  The crate at `/home/learner/lab/tob/decide-task` builds consensus on top of total-order broadcast.
  A `Tob` holds the single agreed order of `Proposal`s. Two functions are stubbed with `todo!()`:

  - `decide(delivered)` returns the first proposal in the delivered sequence (an `Option<&Proposal>`),
    which is the decided value. Because every node delivers the same sequence, every node decides the
    same value.
  - `log_from_slots(slot_decisions)` takes the per-slot consensus decisions and returns the log as a
    `Vec<String>` of their values, in slot order -- the reverse reduction, total-order broadcast out
    of one consensus instance per position.

  When you are done, `cargo test` must pass: the tests check agreement (all nodes decide the same
  first value), validity (the decision was proposed), and that per-slot decisions assemble into one
  agreed log.
folder: /home/learner/lab/tob/decide-task
setup: |
  if [ ! -e /home/learner/lab/tob/decide-task/Cargo.toml ]; then
    mkdir -p /home/learner/lab/tob/decide-task/src
    cd /home/learner/lab/tob/decide-task
    printf '[package]\nname = "tobdecide"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  pub type NodeId = u64;

  #[derive(Clone, Debug, PartialEq)]
  pub struct Proposal {
      pub from: NodeId,
      pub value: String,
  }

  #[derive(Default)]
  pub struct Tob {
      order: Vec<Proposal>,
  }

  impl Tob {
      pub fn new() -> Self { Tob { order: Vec::new() } }
      pub fn broadcast(&mut self, p: Proposal) { self.order.push(p); }
      pub fn delivered(&self) -> &[Proposal] { &self.order }
  }

  pub fn decide(delivered: &[Proposal]) -> Option<&Proposal> {
      todo!("return the first proposal in the delivered sequence")
  }

  pub fn log_from_slots(slot_decisions: &[Proposal]) -> Vec<String> {
      todo!("map each slot's decided proposal to its value, in slot order")
  }
  RS
  fi
hints:
  - "decide: delivered.first() -- a slice's first() already returns Option<&T>."
  - "log_from_slots: slot_decisions.iter().map(|p| p.value.clone()).collect()"
  - "The decision does not depend on which order the broadcast chose, only that it is the same order for every node."
checks:
  - name: "agreement, validity, and the per-slot reduction all hold"
    run: |
      sy-test /home/learner/lab/tob/decide-task <<'RS'
      use tobdecide::{decide, log_from_slots, NodeId, Proposal};

      fn prop(from: NodeId, value: &str) -> Proposal {
          Proposal { from, value: value.to_string() }
      }

      #[test]
      fn agreement_and_validity() {
          let proposed = ["apple", "banana", "cherry"];
          let seq = vec![prop(2, "banana"), prop(1, "apple"), prop(3, "cherry")];
          let a = decide(&seq).unwrap();
          let b = decide(&seq).unwrap();
          assert_eq!(a, b);                               // agreement
          assert!(proposed.contains(&a.value.as_str()));  // validity
          assert_eq!(a.value, "banana");                  // the first delivered
      }

      #[test]
      fn empty_has_no_decision() {
          let seq: Vec<Proposal> = Vec::new();
          assert!(decide(&seq).is_none());
      }

      #[test]
      fn per_slot_builds_one_log() {
          let decided = vec![prop(1, "set x=1"), prop(2, "add 10"), prop(1, "mul 2")];
          let node_a = log_from_slots(&decided);
          let node_b = log_from_slots(&decided);
          assert_eq!(node_a, node_b);
          assert_eq!(node_a, vec!["set x=1", "add 10", "mul 2"]);
      }
      RS
    expect: ok
    timeout: 180
  - name: "the stubs are implemented"
    run: |
      cd /home/learner/lab/tob/decide-task
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED; else echo WIRED; fi
    expect: WIRED
solution: |
  cd /home/learner/lab/tob/decide-task
  cat > src/lib.rs <<'RS'
  pub type NodeId = u64;

  #[derive(Clone, Debug, PartialEq)]
  pub struct Proposal {
      pub from: NodeId,
      pub value: String,
  }

  #[derive(Default)]
  pub struct Tob {
      order: Vec<Proposal>,
  }

  impl Tob {
      pub fn new() -> Self { Tob { order: Vec::new() } }
      pub fn broadcast(&mut self, p: Proposal) { self.order.push(p); }
      pub fn delivered(&self) -> &[Proposal] { &self.order }
  }

  pub fn decide(delivered: &[Proposal]) -> Option<&Proposal> {
      delivered.first()
  }

  pub fn log_from_slots(slot_decisions: &[Proposal]) -> Vec<String> {
      slot_decisions.iter().map(|p| p.value.clone()).collect()
  }
  RS
  cargo test -q
```

The equivalence is the pivot of this whole part. Consensus and the shared log are one problem, so a
Raft cluster is both a decision box and a log, and FLP binds both. The last lesson spends that result:
it builds a linearizable key-value store on top of total-order broadcast, getting strong consistency
straight from the order the log provides -- and meeting the one place, reads, where the order alone is
not quite enough.
