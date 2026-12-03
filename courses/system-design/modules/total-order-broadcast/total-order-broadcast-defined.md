---
id: total-order-broadcast-defined
title: "Total-order broadcast defined"
summary: "Total-order broadcast (also called atomic broadcast) is a way to send messages to a group of nodes with two promises: every message reaches every node, and every node delivers the messages in the same order. That second promise is the whole point, and it is exactly a shared append-only log that every node agrees on. This lesson defines the two properties precisely, separates receiving a message from delivering it, and shows with a tiny Rust state machine why the same order -- not merely the same set -- is what keeps two replicas identical."
minutes: 28
objectives:
  - "Define total-order broadcast by its two safety properties: reliable delivery and totally ordered delivery"
  - "Explain why total-order broadcast is the same thing as a shared append-only log every node agrees on"
  - "Separate receiving a message off the network from delivering it to the application, and say why a node must sometimes hold a message back"
  - "Show with a deterministic state machine that the order of operations, not just the set, decides the final state"
  - "Name where the order is fixed and why it can never be changed after delivery"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Chapter 10)"
    url: https://dataintensive.net/
  - title: "Time, Clocks, and the Ordering of Events in a Distributed System (Lamport, 1978)"
    url: https://lamport.azurewebsites.net/pubs/time-clocks.pdf
resources:
  - title: "Implementing Fault-Tolerant Services Using the State Machine Approach (Schneider, 1990)"
    url: https://www.cs.cornell.edu/fbs/publications/SMSurvey.pdf
    kind: reference
  - title: "The Log: What every software engineer should know about real-time data's unifying abstraction"
    url: https://engineering.linkedin.com/distributed-systems/log-what-every-software-engineer-should-know-about-real-time-datas-unifying-abstraction
    kind: article
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

The last few modules were about what a group of nodes cannot easily agree on: whether a value is
stale, whether a node is dead, which write happened first. This module is about the one primitive
that, if you had it, would make most of those problems go away. It is called **total-order
broadcast**, or sometimes **atomic broadcast**, and the clean way to picture it is a single
append-only log that every node in the group sees identically. You hand it a message, and some time
later every node is handed that message, and every node is handed the messages in the *same order* as
every other node.

That sounds modest. It is not. If you have total-order broadcast you can build a linearizable
database, elect a leader, hold a lock, and replicate a state machine, and the next two lessons do
exactly that. The reason it is powerful is the same reason it is hard to build: the second promise,
same order everywhere, is equivalent to solving consensus, which the next lesson proves. For now we
only need to pin down *what the primitive is*, precisely enough that you could test an implementation
against the definition.

## The two properties

A plain broadcast just means "send this message to every node in the group". There are several
strengths of it, and they form a ladder: best-effort (messages may be lost), reliable (no message is
lost), FIFO (messages from the *same* sender arrive in send order), causal (messages arrive in an
order that respects happens-before). Total-order broadcast sits at the top, and it is defined by two
properties that must both hold:

1. **Reliable delivery.** No message is lost. More precisely, if a message is delivered to *one*
   node that stays up, it is delivered to *all* nodes that stay up. There is no message that reaches
   half the group and stops.
2. **Totally ordered delivery.** Messages are delivered to every node in the same order. If node A
   delivers message `m1` before `m2`, then every other node also delivers `m1` before `m2`. Nobody
   sees a different order, ever.

Those two together are the definition. Notice what the second one is really saying: there is a single
sequence of messages -- call it the log -- and every node reads that one sequence from the front,
missing none and reordering none. The order is not "roughly the same" or "the same per sender"; it is
one global order that all nodes obey.

```mermaid
flowchart TB
  P1[producer 1] --> SEQ
  P2[producer 2] --> SEQ
  P3[producer 3] --> SEQ["total-order broadcast<br/>(one agreed sequence)"]
  SEQ --> L["the log:<br/>m1, m2, m3, m4, ..."]
  L --> A["node A delivers<br/>m1, m2, m3, m4"]
  L --> B["node B delivers<br/>m1, m2, m3, m4"]
  L --> C["node C delivers<br/>m1, m2, m3, m4"]
```

The log is not a metaphor you can take or leave; it *is* the primitive. "Append to the log" is
broadcast a message. "Read the next entry" is deliver the next message. Every node reading the same
log from the start, in order, is total-order broadcast. When you see a Kafka partition, a Raft log,
or a database replication stream, you are looking at an implementation of this definition with extra
features bolted on.

## Receiving is not delivering

Here is the subtlety that trips people up, and it is the reason the word *deliver* keeps appearing
instead of *receive*. A node can **receive** a message off the network -- the bytes have arrived in
its socket -- long before it is allowed to **deliver** that message to the application. It must hold
the message back until it knows the message's position in the global order.

Think about why. Suppose node C receives `m4` from the network before it has received `m2` and `m3`,
because packets took different paths. Total-order broadcast forbids C from delivering `m4` now,
because the order says `m2` and `m3` come first and some other node may already have delivered them.
So C must buffer `m4` and wait until `m2` and `m3` are ready, then deliver all three in order. The
protocol underneath is free to shuffle packets however the network shuffles them; the *delivery*
boundary is where the ordering guarantee is enforced.

```mermaid
sequenceDiagram
  participant Net as network
  participant C as node C (buffer)
  participant App as application on C
  Net->>C: receive m4 (arrives early)
  Note over C: hold m4 back -- its turn has not come
  Net->>C: receive m2
  C->>App: deliver m2
  Net->>C: receive m3
  C->>App: deliver m3
  C->>App: deliver m4
  Note over App: delivered in order m2, m3, m4
```

This is why you cannot bolt total-order broadcast on as a thin wrapper over UDP. "Receive" is cheap
and the network gives it to you; "deliver in a fixed global order with nothing lost" is the expensive
part, and it is expensive precisely because agreeing on that order is consensus.

## The order is fixed, and it is fixed forever

One more property falls out of the definition and matters enormously for what you can build. The
order is decided **at delivery time**, and once a message has been delivered it can never be moved,
removed, or have another message inserted before it. The log only grows at the end.

Contrast that with an ordinary database, where you can `UPDATE` a row you wrote yesterday or
`DELETE` it, effectively rewriting history. Total-order broadcast has no such move. If you got the
order wrong -- delivered a "withdraw \$100" before the "deposit \$100" that should have funded it --
there is no going back and swapping them; the only thing you can do is append a *new* message that
compensates. This append-only, no-rewrite shape is restrictive, and it is exactly what makes the log
usable as the single source of truth for a replicated system: every node that has read up to position
`n` is guaranteed to agree with every other node about everything through position `n`, because that
prefix can never change under them.

## Why the order, not the set, is what matters

It is tempting to think the important promise is "everyone gets all the messages" and the ordering is
a nicety. It is the other way round. Reliable delivery alone -- everyone gets the same *set* of
messages, in whatever order -- is not enough to keep two replicas identical, and the reason is that
operations usually do not commute.

This is the heart of **state machine replication**: if every replica starts in the same state and
applies the same operations in the same order, and each operation is deterministic, then every
replica ends in the same state. Drop the words "in the same order" and the conclusion collapses. Let
us make that concrete with a tiny state machine -- a single integer register that understands set,
add, and multiply.

```rust
//! A deterministic state machine: a single integer register.
//! Same ops in the same order => same state. That is the whole promise.

#[derive(Clone, Debug, PartialEq)]
pub enum Op {
    Set(i64), // x := n
    Add(i64), // x := x + n
    Mul(i64), // x := x * n
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Register {
    pub x: i64,
    pub applied: u64, // how many messages this replica has delivered
}

impl Register {
    /// Deliver one message: apply it to the state. Deterministic.
    pub fn deliver(&mut self, op: &Op) {
        match op {
            Op::Set(n) => self.x = *n,
            Op::Add(n) => self.x += *n,
            Op::Mul(n) => self.x *= *n,
        }
        self.applied += 1;
    }

    /// Deliver a whole log, front to back.
    pub fn deliver_all(&mut self, log: &[Op]) {
        for op in log {
            self.deliver(op);
        }
    }
}
```

`Add` and `Mul` do not commute: `(x + 10) * 2` is not `(x * 2) + 10`. So the *order* in which a
replica delivers them is part of the input, not an incidental detail. Build the crate and run the two
tests: one gives two replicas the same log and watches them converge, the other gives them the same
*set* of operations in different orders and watches them diverge.

```console runnable
$ mkdir -p ~/lab/tob/sm/src && cd ~/lab/tob/sm
$ cat > Cargo.toml <<'EOF'
[package]
name = "tobsm"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
#[derive(Clone, Debug, PartialEq)]
pub enum Op {
    Set(i64),
    Add(i64),
    Mul(i64),
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Register {
    pub x: i64,
    pub applied: u64,
}

impl Register {
    pub fn deliver(&mut self, op: &Op) {
        match op {
            Op::Set(n) => self.x = *n,
            Op::Add(n) => self.x += *n,
            Op::Mul(n) => self.x *= *n,
        }
        self.applied += 1;
    }
    pub fn deliver_all(&mut self, log: &[Op]) {
        for op in log { self.deliver(op); }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn same_order_converges() {
        // (((0) set 1) + 10) * 2 = 22
        let log = vec![Op::Set(1), Op::Add(10), Op::Mul(2)];
        let mut a = Register::default();
        let mut b = Register::default();
        a.deliver_all(&log);
        b.deliver_all(&log);
        assert_eq!(a, b);     // two replicas, same order, identical state
        assert_eq!(a.x, 22);
        assert_eq!(a.applied, 3);
    }

    #[test]
    fn same_set_different_order_diverges() {
        // Both replicas deliver the SAME three operations -- just not in the
        // same order. Reliable delivery held; total order did not.
        let mut a = Register::default();
        a.deliver_all(&[Op::Set(1), Op::Add(10), Op::Mul(2)]); // (1+10)*2 = 22
        let mut b = Register::default();
        b.deliver_all(&[Op::Set(1), Op::Mul(2), Op::Add(10)]); // (1*2)+10 = 12
        assert_ne!(a, b);
        assert_eq!(a.x, 22);
        assert_eq!(b.x, 12);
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

The second test is the lesson in one assertion. Both replicas received the identical set of three
messages -- reliable delivery was satisfied in full -- and they still ended up holding different
numbers, 22 against 12, because one delivered the multiply before the add and the other after. A
system that guaranteed only that everyone gets every message, with no promise about order, would let
this happen in production, and your two replicas of a bank balance would silently disagree. Total
order is the property that forbids it.

## What total-order broadcast is not

It is worth drawing three boundaries, because each is a thing people assume comes for free and does
not.

It is **not** timestamp ordering. Giving every message a wall-clock timestamp and sorting by it does
not produce a total order you can rely on, because clocks disagree (you saw this in the clocks
module) and two messages can carry the same or out-of-sequence timestamps. The order in total-order
broadcast is an agreed sequence, not a function of anyone's clock.

It is **not** per-sender ordering. FIFO broadcast guarantees that messages from one sender arrive in
the order that sender sent them, which is weaker: it says nothing about how one sender's messages
interleave with another's, and the interleaving is exactly where two replicas diverge.

And it is **not** causal ordering. Causal broadcast respects happens-before, so a reply never arrives
before the message it answers, but it leaves *concurrent* messages free to arrive in any order on
different nodes. Total-order broadcast orders even concurrent messages the same way everywhere, which
is strictly stronger and, not coincidentally, strictly harder. That extra strength is what the next
lesson shows is equivalent to consensus.

```quiz
id: tob-two-properties
question: "Which pair of properties defines total-order broadcast?"
options:
  - text: "Reliable delivery (a message delivered to one surviving node is delivered to all) and totally ordered delivery (every node delivers messages in the same order)"
    correct: true
  - text: "Low latency and high throughput, measured at the 99th percentile"
    correct: false
  - text: "FIFO delivery per sender and at-least-once delivery"
    correct: false
  - text: "Messages are delivered in timestamp order and no message is delivered twice"
    correct: false
explain: "Total-order broadcast is defined by exactly two safety properties. Reliable delivery means no message is lost between surviving nodes: if one delivers it, all do. Totally ordered delivery means there is a single global order that every node obeys -- if A delivers m1 before m2, so does everyone. Latency and throughput are implementation qualities, not the definition. FIFO per sender is strictly weaker (it says nothing about interleaving across senders), and timestamp order is not reliable because clocks disagree."
```

```quiz
id: tob-receive-vs-deliver
question: "A node receives message m4 off the network before it has received m2 and m3. Under total-order broadcast, what must it do?"
options:
  - text: "Buffer m4 and hold it back; deliver it to the application only after m2 and m3 have been delivered, so the global order is preserved"
    correct: true
  - text: "Deliver m4 immediately, since it has arrived, and deliver m2 and m3 whenever they turn up"
    correct: false
  - text: "Drop m4, because receiving it out of order means it was corrupted"
    correct: false
  - text: "Deliver m4 but mark it provisional, then reorder the application's view later"
    correct: false
explain: "Receiving bytes off the network and delivering a message to the application are different events, and the ordering guarantee lives at delivery. The network may reorder packets freely, so a node often receives a later message first. It must buffer that message until its turn comes in the agreed order, then deliver it. Delivering early would let this node see m4 before m2 while another node sees m2 first, breaking total order. There is no retroactive reordering of what the application has already been shown."
```

```quiz
id: tob-order-not-set
question: "Two replicas both deliver the exact same set of operations -- Set(1), Add(10), Mul(2) -- but one delivers Mul before Add. What happens, and what does it show?"
options:
  - text: "They diverge (22 versus 12); it shows that reliable delivery of the same set is not enough -- because operations do not commute, identical state requires the same order"
    correct: true
  - text: "They converge, because they processed the same set of operations"
    correct: false
  - text: "They diverge, but only because one of them dropped a message"
    correct: false
  - text: "The multiply is rejected as a duplicate, so both end at 11"
    correct: false
explain: "Both replicas got all three messages, so reliable delivery held completely -- yet they ended at different values because Add and Mul do not commute: (1+10)*2 = 22 but (1*2)+10 = 12. This is why state machine replication insists on the same operations in the same order, not merely the same set. The ordering is part of the input. A broadcast primitive that guaranteed only the set would let two replicas of the same data silently disagree."
```

```quiz
id: tob-append-only
question: "Why can total-order broadcast never reorder, remove, or insert before a message that has already been delivered?"
options:
  - text: "Because a node that has read up to position n must be able to trust that prefix forever; the log grows only at the end, so every node agrees on everything through n and compensation is done by appending, not rewriting"
    correct: true
  - text: "Because the messages are encrypted and cannot be edited"
    correct: false
  - text: "It can reorder, as long as it does so on every node at once"
    correct: false
  - text: "Because reordering would change the wall-clock timestamps, which are immutable"
    correct: false
explain: "The order is fixed at delivery and the log is append-only. That immutability of the delivered prefix is precisely what makes the log usable as a single source of truth: once a node has read through position n, no later event can change its view of that prefix, so all nodes that have reached n agree about it. If an earlier message turns out to be wrong, you cannot swap it out -- you append a new compensating message. This is unlike an ordinary database, which lets you update or delete history in place."
```

```mistakes
- mistake: "Treating reliable delivery (everyone gets every message) as sufficient for replicas to stay identical"
  fix: "It is not, because operations rarely commute. Two replicas can receive the identical set of messages and still diverge if they apply them in different orders. State machine replication needs the same operations in the same order; total-order broadcast is what supplies the order."
- mistake: "Ordering messages by a wall-clock timestamp and calling it total order"
  fix: "Clocks on different nodes disagree and can even run backwards, so timestamps do not yield a single agreed sequence. Total order is an agreed position in a log, decided by the protocol, not read off anyone's clock."
- mistake: "Delivering a message to the application as soon as it is received off the network"
  fix: "Receiving and delivering are different events. A node may receive a later message first; it must buffer it and deliver it only when its turn comes in the global order. The ordering guarantee is enforced at the delivery boundary, which is why a thin wrapper over UDP cannot provide total-order broadcast."
- mistake: "Assuming FIFO or causal broadcast is good enough when you mean total order"
  fix: "FIFO orders only one sender's messages relative to each other; causal orders only messages related by happens-before. Both leave concurrent messages free to interleave differently on different nodes, which is where replicas diverge. Total-order broadcast orders even concurrent messages identically everywhere, and that extra strength is equivalent to consensus."
```

## Practice

```task
id: xtob-order-decides-state
title: "Same set, different order, different state"
goal: |
  The crate at `/home/learner/lab/tob/order-task` is a deterministic state machine: an integer
  `Register` with `Set`, `Add` and `Mul` operations. `deliver` and `deliver_all` are stubbed with
  `todo!()`.

  Implement them so a replica applies a delivered log in order:

  - `deliver(op)` applies one operation to `self.x` -- `Set(n)` sets it to `n`, `Add(n)` adds `n`,
    `Mul(n)` multiplies by `n` -- and increments `self.applied` by one.
  - `deliver_all(log)` delivers every op in the slice, front to back.

  When you are done, `cargo test` must pass. The tests prove the point of the lesson: two replicas
  given the same log converge, and two replicas given the same set of operations in different orders
  diverge, because the operations do not commute.
folder: /home/learner/lab/tob/order-task
setup: |
  if [ ! -e /home/learner/lab/tob/order-task/Cargo.toml ]; then
    mkdir -p /home/learner/lab/tob/order-task/src
    cd /home/learner/lab/tob/order-task
    printf '[package]\nname = "tobsm"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  #[derive(Clone, Debug, PartialEq)]
  pub enum Op {
      Set(i64),
      Add(i64),
      Mul(i64),
  }

  #[derive(Clone, Debug, Default, PartialEq)]
  pub struct Register {
      pub x: i64,
      pub applied: u64,
  }

  impl Register {
      pub fn deliver(&mut self, op: &Op) {
          todo!("apply op to self.x (Set/Add/Mul) and increment self.applied")
      }
      pub fn deliver_all(&mut self, log: &[Op]) {
          todo!("deliver every op in the slice, front to back")
      }
  }
  RS
  fi
hints:
  - "deliver: match op { Op::Set(n) => self.x = *n, Op::Add(n) => self.x += *n, Op::Mul(n) => self.x *= *n } then self.applied += 1;"
  - "deliver_all: for op in log { self.deliver(op); }"
  - "The ops take &i64 inside the match arms because op is a reference, so dereference with *n."
checks:
  - name: "two replicas converge on the same log and diverge on a reordered one"
    run: |
      sy-test /home/learner/lab/tob/order-task <<'RS'
      use tobsm::{Op, Register};

      #[test]
      fn same_order_converges() {
          let log = vec![Op::Set(1), Op::Add(10), Op::Mul(2)];
          let mut a = Register::default();
          let mut b = Register::default();
          a.deliver_all(&log);
          b.deliver_all(&log);
          assert_eq!(a, b);
          assert_eq!(a.x, 22);
          assert_eq!(a.applied, 3);
      }

      #[test]
      fn same_set_different_order_diverges() {
          let mut a = Register::default();
          a.deliver_all(&[Op::Set(1), Op::Add(10), Op::Mul(2)]);
          let mut b = Register::default();
          b.deliver_all(&[Op::Set(1), Op::Mul(2), Op::Add(10)]);
          assert_ne!(a, b);
          assert_eq!(a.x, 22);
          assert_eq!(b.x, 12);
      }
      RS
    expect: ok
    timeout: 180
  - name: "the stubs are implemented"
    run: |
      cd /home/learner/lab/tob/order-task
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED; else echo WIRED; fi
    expect: WIRED
solution: |
  cd /home/learner/lab/tob/order-task
  cat > src/lib.rs <<'RS'
  #[derive(Clone, Debug, PartialEq)]
  pub enum Op {
      Set(i64),
      Add(i64),
      Mul(i64),
  }

  #[derive(Clone, Debug, Default, PartialEq)]
  pub struct Register {
      pub x: i64,
      pub applied: u64,
  }

  impl Register {
      pub fn deliver(&mut self, op: &Op) {
          match op {
              Op::Set(n) => self.x = *n,
              Op::Add(n) => self.x += *n,
              Op::Mul(n) => self.x *= *n,
          }
          self.applied += 1;
      }
      pub fn deliver_all(&mut self, log: &[Op]) {
          for op in log { self.deliver(op); }
      }
  }
  RS
  cargo test -q
```

You now have the definition and the one experiment that justifies it: total-order broadcast is a
shared append-only log, defined by reliable delivery and a single global order, and it is the order,
not the set, that keeps replicas identical. The obvious next question is how hard it is to build. The
next lesson answers that by showing total-order broadcast and consensus are the same problem: if you
can solve one you can solve the other, so neither is easier than the other.
