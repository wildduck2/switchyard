---
id: building-on-broadcast
title: "Building on broadcast"
summary: "With total-order broadcast in hand you can build a linearizable key-value store almost for free: route every write through the log, have each replica apply the delivered writes in order, and all replicas stay identical. The subtlety is reads. A plain local read can be stale because a replica may be behind on the log, so a linearizable read has to sync through the log first. This lesson builds the store in Rust, implements a linearizable compare-and-set (the unique-username claim), and shows the stale-read trap and the sync that fixes it."
minutes: 34
objectives:
  - "Build a replicated key-value store by routing every write through total-order broadcast and applying delivered writes in order"
  - "Explain why writes through the log give every replica identical state (state machine replication)"
  - "Implement a linearizable compare-and-set where the first claim in the delivered order wins and every replica agrees"
  - "Show why a naive local read is not linearizable, and fix it by syncing through the log before reading"
  - "Say what total-order broadcast does not give you directly: knowing your own write's outcome, which you learn by waiting for it to be delivered back"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Chapter 10)"
    url: https://dataintensive.net/
  - title: "Implementing Fault-Tolerant Services Using the State Machine Approach (Schneider, 1990)"
    url: https://www.cs.cornell.edu/fbs/publications/SMSurvey.pdf
resources:
  - title: "In Search of an Understandable Consensus Algorithm (Raft, Ongaro, Ousterhout, 2014)"
    url: https://raft.github.io/raft.pdf
    kind: reference
  - title: "Linearizability: A Correctness Condition for Concurrent Objects (Herlihy, Wing, 1990)"
    url: https://cs.brown.edu/~mph/HerlihyW90/p463-herlihy.pdf
    kind: reference
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

You have the log, and you have the proof that building it is consensus. Now spend it. This lesson
builds a **linearizable key-value store** on top of total-order broadcast, and the striking thing is
how little work the writes take: the order the log already provides does almost all of it. The one
place you have to be careful is reads, and understanding why is understanding what linearizability
actually demands.

Recall linearizability from earlier in this part: the system behaves as if there is a single copy of
the data and every operation takes effect instantaneously at some point between its start and its
finish. A total-order broadcast log is a single agreed sequence of operations -- which is suspiciously
close to "a single copy that everyone agrees on". The job of this lesson is to turn that near-match
into an exact one.

## Writes are easy: send them through the log

The construction for writes is state machine replication, which you built in miniature two lessons
ago. Every write is a message. To do a write, a node **broadcasts** it through the log rather than
touching its local state directly. Every replica **delivers** the writes in the one global order and
applies each to its local copy. Because all replicas start empty, apply the same operations in the
same order, and each operation is deterministic, every replica holds identical state. No replica is
ever in a state another replica was not also in at the same log position.

```mermaid
flowchart TB
  C["client: put name=alice"] --> B["broadcast through the log"]
  B --> L["log: ... put, claim, put ..."]
  L --> R1["replica 1 delivers in order,<br/>applies to its map"]
  L --> R2["replica 2 delivers in order,<br/>applies to its map"]
  L --> R3["replica 3 delivers in order,<br/>applies to its map"]
  R1 --> S["identical state on every replica"]
  R2 --> S
  R3 --> S
```

Notice what is *not* in that picture: a client never writes to a replica's map. The only way state
changes is by delivering a log entry. That discipline -- all mutation flows through the log -- is what
makes the replicas provably equal, and it is the rule you break at your peril.

## A linearizable compare-and-set: the unique claim

A plain `put` is already useful, but the operation that shows the power of the log is **compare-and-set**:
change a value only if it currently holds some expected value, atomically. The canonical example, the
one from Designing Data-Intensive Applications, is registering a **unique username**: two users both
try to claim `alice`, and exactly one must win, with every replica agreeing on which.

Here is why the log makes this trivial where it is otherwise maddening. Both users broadcast a claim
for `alice`. The log puts the two claims in *some* order -- say user 1's first. Every replica delivers
user 1's claim first and user 2's second. Each replica applies the rule "a claim succeeds only if the
key is still unowned": the first claim finds `alice` free and takes it, the second finds `alice`
already owned and fails. Because every replica sees the same first claim, every replica agrees that
user 1 won. This is a linearizable compare-and-set, and the log gave it to you by giving you the
order.

```mermaid
sequenceDiagram
  participant U1 as user 1
  participant U2 as user 2
  participant L as log (total order)
  participant R as every replica
  U1->>L: claim "alice"
  U2->>L: claim "alice"
  Note over L: the agreed order is claim(U1), claim(U2)
  L->>R: deliver claim(U1)  -> alice free, U1 wins
  L->>R: deliver claim(U2)  -> alice taken, U2 fails
  Note over R: every replica agrees: alice belongs to U1
```

## Reads are the subtle part

Now the trap. You might think a read is free: just look at the local map. But a replica can be
**behind** on the log -- it has delivered up to position 5 while the log is already at position 9 --
and a local read of a behind replica returns **stale** data. If a write committed at position 7 and
you read a replica that is only at position 5, you will not see it, even though from the client's
point of view the write "already happened". That is sequential consistency at best, not
linearizability: a single global copy would always show the latest write.

The fix is to **sync through the log before reading.** DDIA gives three ways; they are all the same
idea -- make sure you have seen everything ordered before your read:

1. **Sequence reads through the log.** Append the read itself as a message; when it is delivered, you
   know every earlier write is already applied, so read your local state at that moment. The read
   takes its linearization point from its log position.
2. **Sync (the cheap version of the same thing).** Append a no-op marker and wait until *that* marker
   is delivered back to you. When it arrives, you have delivered everything the log held when you
   asked, so a local read now is linearizable. You do not have to put the read's value in the log,
   only wait for your position.
3. **Read from a replica that is kept up to date** -- in practice the leader, holding a lease, which
   knows it has the latest committed state. This is what Raft's read-index and leader leases do.

All three come down to the same requirement: **do not read until you have caught up to the log
position that defines "now".** Our store models this directly. Each replica tracks `applied`, how far
down the log it has delivered. A linearizable read names the log `tail` at the time of the read and
refuses to answer -- it reports *stale* -- until `applied` has reached it.

```rust
//! A linearizable key-value store on total-order broadcast. All mutation
//! flows through delivered log commands; reads must catch up before answering.

use std::collections::HashMap;

#[derive(Clone, Debug, PartialEq)]
pub enum Cmd {
    Put { key: String, value: String },
    Claim { key: String, owner: String }, // compare-and-set: succeed iff unowned
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Store {
    kv: HashMap<String, String>,
    owner: HashMap<String, String>, // first claimant wins
    pub applied: u64,               // how many log entries delivered here
}

/// A linearizable read refuses to answer from a replica that has not yet
/// caught up to the log position that defines "now".
#[derive(Debug, PartialEq)]
pub struct Stale {
    pub have: u64,
    pub need: u64,
}

impl Store {
    /// Apply one delivered command, in log order. Deterministic: the same log
    /// yields the same state on every replica. Returns the command's outcome
    /// (a Claim returns whether it won).
    pub fn apply(&mut self, cmd: &Cmd) -> bool {
        self.applied += 1;
        match cmd {
            Cmd::Put { key, value } => {
                self.kv.insert(key.clone(), value.clone());
                true
            }
            Cmd::Claim { key, owner } => {
                if self.owner.contains_key(key) {
                    false // already claimed -- this claim loses
                } else {
                    self.owner.insert(key.clone(), owner.clone());
                    true // first claim wins
                }
            }
        }
    }

    /// Deliver every entry of the log this replica has not applied yet.
    pub fn apply_log(&mut self, log: &[Cmd]) {
        let start = (self.applied as usize).min(log.len());
        for cmd in &log[start..] {
            self.apply(cmd);
        }
    }

    /// A LOCAL read: fast, but may be stale if this replica is behind.
    pub fn read_local(&self, key: &str) -> Option<&String> {
        self.kv.get(key)
    }

    /// A LINEARIZABLE read: valid only once this replica has delivered up to
    /// `tail`, the log's end at read time. Otherwise it reports Stale rather
    /// than returning a value that misses a committed write.
    pub fn read_linearizable(&self, key: &str, tail: u64) -> Result<Option<&String>, Stale> {
        if self.applied < tail {
            Err(Stale { have: self.applied, need: tail })
        } else {
            Ok(self.kv.get(key))
        }
    }

    pub fn owner_of(&self, key: &str) -> Option<&String> {
        self.owner.get(key)
    }
}
```

Build it and run the tests. The first proves two replicas agree on the unique-claim winner regardless
of which replica you ask. The second shows the stale-read trap: a behind replica's local read misses a
committed write, while a linearizable read on that same replica refuses until it syncs.

```console runnable
$ mkdir -p ~/lab/tob/linkv/src && cd ~/lab/tob/linkv
$ cat > Cargo.toml <<'EOF'
[package]
name = "linkv"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
use std::collections::HashMap;

#[derive(Clone, Debug, PartialEq)]
pub enum Cmd {
    Put { key: String, value: String },
    Claim { key: String, owner: String },
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Store {
    kv: HashMap<String, String>,
    owner: HashMap<String, String>,
    pub applied: u64,
}

#[derive(Debug, PartialEq)]
pub struct Stale {
    pub have: u64,
    pub need: u64,
}

impl Store {
    pub fn apply(&mut self, cmd: &Cmd) -> bool {
        self.applied += 1;
        match cmd {
            Cmd::Put { key, value } => {
                self.kv.insert(key.clone(), value.clone());
                true
            }
            Cmd::Claim { key, owner } => {
                if self.owner.contains_key(key) {
                    false
                } else {
                    self.owner.insert(key.clone(), owner.clone());
                    true
                }
            }
        }
    }
    pub fn apply_log(&mut self, log: &[Cmd]) {
        let start = (self.applied as usize).min(log.len());
        for cmd in &log[start..] { self.apply(cmd); }
    }
    pub fn read_local(&self, key: &str) -> Option<&String> {
        self.kv.get(key)
    }
    pub fn read_linearizable(&self, key: &str, tail: u64) -> Result<Option<&String>, Stale> {
        if self.applied < tail {
            Err(Stale { have: self.applied, need: tail })
        } else {
            Ok(self.kv.get(key))
        }
    }
    pub fn owner_of(&self, key: &str) -> Option<&String> {
        self.owner.get(key)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn put(k: &str, v: &str) -> Cmd { Cmd::Put { key: k.into(), value: v.into() } }
    fn claim(k: &str, o: &str) -> Cmd { Cmd::Claim { key: k.into(), owner: o.into() } }

    #[test]
    fn first_claim_wins_and_replicas_agree() {
        // The log's agreed order puts user1's claim before user2's.
        let log = vec![claim("alice", "user1"), claim("alice", "user2")];
        let mut r1 = Store::default();
        let mut r2 = Store::default();
        r1.apply_log(&log);
        r2.apply_log(&log);
        // Both replicas agree alice belongs to user1.
        assert_eq!(r1.owner_of("alice").map(|s| s.as_str()), Some("user1"));
        assert_eq!(r2.owner_of("alice").map(|s| s.as_str()), Some("user1"));
        assert_eq!(r1, r2); // identical state, every byte
    }

    #[test]
    fn claim_outcome_is_won_then_lost() {
        let mut s = Store::default();
        assert_eq!(s.apply(&claim("alice", "user1")), true);  // first wins
        assert_eq!(s.apply(&claim("alice", "user2")), false); // second loses
    }

    #[test]
    fn local_read_is_stale_but_linearizable_read_syncs() {
        let log = vec![put("x", "1"), put("x", "2"), put("x", "3")];
        // This replica is behind: it has only delivered the first entry.
        let mut behind = Store::default();
        behind.apply_log(&log[..1]);
        assert_eq!(behind.applied, 1);
        // A local read sees the stale value it happens to hold.
        assert_eq!(behind.read_local("x").map(|s| s.as_str()), Some("1"));
        // A linearizable read against the true tail (3) refuses -- it will not
        // return a value that misses the committed writes at positions 2 and 3.
        assert_eq!(
            behind.read_linearizable("x", 3),
            Err(Stale { have: 1, need: 3 })
        );
        // Sync: deliver the rest of the log, then the linearizable read works.
        behind.apply_log(&log);
        assert_eq!(behind.applied, 3);
        assert_eq!(behind.read_linearizable("x", 3), Ok(Some(&"3".to_string())));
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

The third test is the lesson. The behind replica cheerfully returns `1` from a local read while the
true value is `3` -- that is the stale read, and it is exactly how an eventually-consistent follower
serves old data. The linearizable read refuses to answer until the replica has caught up to the log's
tail, and once it syncs it returns `3`. The only difference between a stale store and a linearizable
one is that discipline on the read path; the write path was already correct the moment every mutation
went through the log.

## What the log does not give you

Two honest limits, because they shape how you use this in the next parts.

First, total-order broadcast is **asynchronous about your own writes.** When you broadcast a write,
you do not immediately know its position in the log, or even that it made it in -- you learn that only
when the write is **delivered back to you.** So the real pattern for "write and then act on the
result" is: broadcast, wait until your own message is delivered, and only then read the outcome from
local state. The unique-claim example needs this: user 1 does not know it won until its claim comes
back delivered and it sees `alice` is now owned by `user1`. Our `apply` returns the outcome because we
are driving the log by hand; a real client gets that outcome by watching for its message to be
delivered. This "wait for your write to come back" step is where the latency of a consensus write
lives -- one round trip to a majority.

Second, the log gives **ordering, not freshness, to a passive reader.** A replica that has stopped
delivering (crashed, partitioned, or just slow) has a perfectly consistent but frozen view. There is
nothing in "totally ordered delivery" that forces a replica to be *current*; it only forces it to be
*in order*. Freshness is the read-path discipline you just built -- sync to the tail -- and it is why
a linearizable read costs more than a stale one even in a healthy system.

Put those together and you have the shape of every consensus-backed store you will meet: writes are a
round trip to a majority through the log, strongly-consistent reads pay a sync, and stale reads off a
local replica are the cheap escape hatch you reach for only when the application can tolerate them.
Raft, ZooKeeper, etcd, and Spanner's Paxos groups are all this store with production-grade plumbing.

```quiz
id: bob-writes-converge
question: "In this store, why do all replicas end up holding identical state?"
options:
  - text: "Every mutation flows through the log, so each replica delivers the same commands in the same order and applies each deterministically -- state machine replication"
    correct: true
  - text: "Replicas gossip their maps to each other periodically and take the majority value per key"
    correct: false
  - text: "Clients write to all replicas at once over separate connections"
    correct: false
  - text: "A background job compares replicas and copies the newest value everywhere"
    correct: false
explain: "The store never lets a client touch a replica's map directly; the only way state changes is by delivering a log entry. Since total-order broadcast delivers the same commands in the same order to every replica, and each command is deterministic, every replica walks through the identical sequence of states. That is state machine replication, and it is why the replicas are equal byte for byte, not merely eventually similar. Gossip, fan-out writes, and repair jobs are how weaker systems approximate this without a log."
```

```quiz
id: bob-unique-claim
question: "Two users broadcast a claim for the username 'alice'. How does the log make exactly one of them win, with every replica agreeing?"
options:
  - text: "The log puts the two claims in one agreed order; every replica delivers them in that order and applies 'succeed only if still unowned', so the first claim wins everywhere and the second loses everywhere"
    correct: true
  - text: "Each replica picks a winner at random, and they reconcile later"
    correct: false
  - text: "The user with the lower id always wins, by comparing ids at read time"
    correct: false
  - text: "Both claims succeed and the store keeps two owners for alice"
    correct: false
explain: "Compare-and-set becomes trivial once you have a total order. Both claims go into the log, which fixes one order for them. Every replica delivers that same order and applies the deterministic rule that a claim succeeds only if the key is still unowned. The claim delivered first finds alice free and wins; the one delivered second finds alice taken and loses. Because the order is identical on every replica, the winner is identical on every replica -- a linearizable compare-and-set with no extra coordination beyond the log itself."
```

```quiz
id: bob-stale-read
question: "Why is a plain local read of a replica not linearizable, and what is the fix?"
options:
  - text: "A replica can be behind on the log, so its local state misses writes that have already committed at later positions; the fix is to sync -- catch up to the log's tail (or sequence the read through the log) before answering"
    correct: true
  - text: "Local reads are fine; linearizability only constrains writes"
    correct: false
  - text: "Local reads return future values, so you must wait for them to settle"
    correct: false
  - text: "The fix is to read from two replicas and average the results"
    correct: false
explain: "Totally ordered delivery guarantees order, not currency. A replica that has delivered up to position 5 while the log is at 9 holds a consistent but stale view, and a local read of it misses the writes at 6 through 9 even though a client considers them done. That is sequential consistency, not linearizability, which requires behaving like a single up-to-date copy. The fix is to sync the read to the log tail -- append the read or a marker and wait for it to be delivered, or read from a leader that is known current -- so the read reflects everything ordered before it."
```

```quiz
id: bob-write-ack
question: "After a client broadcasts a write through the log, how does it learn the write's outcome (its position, or whether its claim won)?"
options:
  - text: "It waits until its own message is delivered back to it; only then does it know the write's position and can read the outcome from local state -- this wait is where a consensus write's latency lives"
    correct: true
  - text: "The broadcast call returns the position synchronously, before any node has delivered the message"
    correct: false
  - text: "It never finds out; log writes are fire-and-forget"
    correct: false
  - text: "It polls a central coordinator that tracks every write's status out of band"
    correct: false
explain: "Total-order broadcast is asynchronous about your own writes: broadcasting hands the message to the protocol but does not tell you its position, because the position is not decided until the message is ordered and delivered. So the client waits for its own message to come back delivered, and at that moment it knows everything ordered before it and can read the result -- for the unique claim, whether it was the first to take the key. That round trip to a majority is the cost of a strongly consistent write, and it is why such writes are slower than a local one."
```

```mistakes
- mistake: "Letting a client write directly to a replica's local state instead of through the log"
  fix: "The moment one mutation bypasses the log, replicas can diverge, because that change is not in the one agreed order every other replica replays. All mutation must flow through delivered log commands; that discipline is the entire reason the replicas stay identical."
- mistake: "Serving a strongly consistent read from a replica's local state without syncing"
  fix: "A replica may be behind on the log and return a value that misses committed writes. For a linearizable read, catch up to the log's tail first -- sequence the read through the log, wait for a marker to be delivered, or read from a leader known to be current. Only reach for an unsynced local read when the application tolerates staleness."
- mistake: "Assuming a broadcast write is done the instant you call broadcast"
  fix: "Broadcasting only hands the message to the protocol; its position and outcome are known only once it is delivered back to you. Wait for your own message to come back before acting on the result. That round trip to a majority is the latency of a consensus write, and skipping the wait means acting on a write that may not have committed."
- mistake: "Thinking total-order broadcast forces replicas to be up to date"
  fix: "It forces order, not freshness. A crashed, partitioned, or slow replica has a consistent but frozen view and is perfectly within the guarantee. Currency is a read-path concern you enforce by syncing to the tail, which is why a linearizable read costs more than a stale one even when nothing is broken."
```

## Practice

```task
id: xbob-linearizable-claim
title: "A linearizable claim and a synced read"
goal: |
  The crate at `/home/learner/lab/tob/linkv-task` is a replicated key-value store on total-order
  broadcast. `apply_log`, `read_local` and `owner_of` are written. Two methods are stubbed with
  `todo!()`:

  - `apply(cmd)` applies one delivered command and increments `self.applied`. A `Put` inserts into
    `self.kv` and returns `true`. A `Claim` is a compare-and-set: if `self.owner` already has the key
    it returns `false` (the claim loses), otherwise it inserts the owner and returns `true` (the first
    claim wins).
  - `read_linearizable(key, tail)` returns `Err(Stale { have, need })` when `self.applied` is less
    than `tail` (the replica is behind the log's end), and otherwise `Ok(self.kv.get(key))`.

  When you are done, `cargo test` must pass. The tests prove two replicas agree on the unique-claim
  winner, and that a behind replica's linearizable read refuses until it syncs to the tail.
folder: /home/learner/lab/tob/linkv-task
setup: |
  if [ ! -e /home/learner/lab/tob/linkv-task/Cargo.toml ]; then
    mkdir -p /home/learner/lab/tob/linkv-task/src
    cd /home/learner/lab/tob/linkv-task
    printf '[package]\nname = "linkv"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  use std::collections::HashMap;

  #[derive(Clone, Debug, PartialEq)]
  pub enum Cmd {
      Put { key: String, value: String },
      Claim { key: String, owner: String },
  }

  #[derive(Clone, Debug, Default, PartialEq)]
  pub struct Store {
      kv: HashMap<String, String>,
      owner: HashMap<String, String>,
      pub applied: u64,
  }

  #[derive(Debug, PartialEq)]
  pub struct Stale {
      pub have: u64,
      pub need: u64,
  }

  impl Store {
      pub fn apply(&mut self, cmd: &Cmd) -> bool {
          todo!("increment applied; Put inserts and returns true; Claim is CAS: false if owned, else insert owner and return true")
      }
      pub fn apply_log(&mut self, log: &[Cmd]) {
          let start = (self.applied as usize).min(log.len());
          for cmd in &log[start..] { self.apply(cmd); }
      }
      pub fn read_local(&self, key: &str) -> Option<&String> {
          self.kv.get(key)
      }
      pub fn read_linearizable(&self, key: &str, tail: u64) -> Result<Option<&String>, Stale> {
          todo!("Err(Stale) if applied < tail, else Ok(self.kv.get(key))")
      }
      pub fn owner_of(&self, key: &str) -> Option<&String> {
          self.owner.get(key)
      }
  }
  RS
  fi
hints:
  - "apply: self.applied += 1; then match cmd. Put => { self.kv.insert(key.clone(), value.clone()); true }."
  - "Claim: if self.owner.contains_key(key) { false } else { self.owner.insert(key.clone(), owner.clone()); true }."
  - "read_linearizable: if self.applied < tail { Err(Stale { have: self.applied, need: tail }) } else { Ok(self.kv.get(key)) }."
checks:
  - name: "unique claim agrees across replicas and the linearizable read syncs"
    run: |
      sy-test /home/learner/lab/tob/linkv-task <<'RS'
      use linkv::{Cmd, Stale, Store};

      fn put(k: &str, v: &str) -> Cmd { Cmd::Put { key: k.into(), value: v.into() } }
      fn claim(k: &str, o: &str) -> Cmd { Cmd::Claim { key: k.into(), owner: o.into() } }

      #[test]
      fn first_claim_wins_and_replicas_agree() {
          let log = vec![claim("alice", "user1"), claim("alice", "user2")];
          let mut r1 = Store::default();
          let mut r2 = Store::default();
          r1.apply_log(&log);
          r2.apply_log(&log);
          assert_eq!(r1.owner_of("alice").map(|s| s.as_str()), Some("user1"));
          assert_eq!(r2.owner_of("alice").map(|s| s.as_str()), Some("user1"));
          assert_eq!(r1, r2);
      }

      #[test]
      fn claim_outcome_won_then_lost() {
          let mut s = Store::default();
          assert_eq!(s.apply(&claim("alice", "user1")), true);
          assert_eq!(s.apply(&claim("alice", "user2")), false);
      }

      #[test]
      fn stale_local_vs_synced_linearizable() {
          let log = vec![put("x", "1"), put("x", "2"), put("x", "3")];
          let mut behind = Store::default();
          behind.apply_log(&log[..1]);
          assert_eq!(behind.read_local("x").map(|s| s.as_str()), Some("1"));
          assert_eq!(behind.read_linearizable("x", 3), Err(Stale { have: 1, need: 3 }));
          behind.apply_log(&log);
          assert_eq!(behind.read_linearizable("x", 3), Ok(Some(&"3".to_string())));
      }
      RS
    expect: ok
    timeout: 180
  - name: "the stubs are implemented"
    run: |
      cd /home/learner/lab/tob/linkv-task
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED; else echo WIRED; fi
    expect: WIRED
solution: |
  cd /home/learner/lab/tob/linkv-task
  cat > src/lib.rs <<'RS'
  use std::collections::HashMap;

  #[derive(Clone, Debug, PartialEq)]
  pub enum Cmd {
      Put { key: String, value: String },
      Claim { key: String, owner: String },
  }

  #[derive(Clone, Debug, Default, PartialEq)]
  pub struct Store {
      kv: HashMap<String, String>,
      owner: HashMap<String, String>,
      pub applied: u64,
  }

  #[derive(Debug, PartialEq)]
  pub struct Stale {
      pub have: u64,
      pub need: u64,
  }

  impl Store {
      pub fn apply(&mut self, cmd: &Cmd) -> bool {
          self.applied += 1;
          match cmd {
              Cmd::Put { key, value } => {
                  self.kv.insert(key.clone(), value.clone());
                  true
              }
              Cmd::Claim { key, owner } => {
                  if self.owner.contains_key(key) {
                      false
                  } else {
                      self.owner.insert(key.clone(), owner.clone());
                      true
                  }
              }
          }
      }
      pub fn apply_log(&mut self, log: &[Cmd]) {
          let start = (self.applied as usize).min(log.len());
          for cmd in &log[start..] { self.apply(cmd); }
      }
      pub fn read_local(&self, key: &str) -> Option<&String> {
          self.kv.get(key)
      }
      pub fn read_linearizable(&self, key: &str, tail: u64) -> Result<Option<&String>, Stale> {
          if self.applied < tail {
              Err(Stale { have: self.applied, need: tail })
          } else {
              Ok(self.kv.get(key))
          }
      }
      pub fn owner_of(&self, key: &str) -> Option<&String> {
          self.owner.get(key)
      }
  }
  RS
  cargo test -q
```

That is the payoff of the whole part. A single agreed order -- total-order broadcast, which is
consensus, which Raft implements -- turns into a linearizable store with almost no extra machinery:
writes flow through the log and every replica converges, a compare-and-set is won by whoever the log
orders first, and the only real care goes into syncing reads to the tail. The next module takes the
protocol apart from the other side, with two-phase commit, to see what you get when you try to agree
*without* a consensus log underneath -- and why it blocks.
