---
id: testing-for-linearizability
title: "Testing for linearizability"
summary: "The definition from the last lesson is a yes-or-no question about a recorded execution: does there exist one ordering of the operations that respects real time and the object's rules? This lesson turns that question into a program. You record a history of calls and returns against a register, then search for a valid linearization with the Wing-and-Gong algorithm that real checkers like Knossos and Porcupine use: repeatedly pick an operation that nothing forces to come later, apply it to a model, and recurse, memoising dead states so the search does not explode. You build it in Rust, prove it accepts a good history and rejects the backwards-read from the previous lesson, and see why the problem is hard in the worst case."
minutes: 34
objectives:
  - "Represent a history as operations with a call time, a return time, and an observed result"
  - "State the rule for which operation may be linearized next: one that no still-pending operation wholly precedes"
  - "Implement the Wing-and-Gong search that tries each eligible operation against a model and backtracks"
  - "Memoise on the pair (completed-set, model-state) and explain why that keeps an exponential search tractable"
  - "Run the checker against a linearizable and a non-linearizable history and read the verdict"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Chapter 10)"
    url: https://dataintensive.net/
  - title: "Linearizability: A Correctness Condition for Concurrent Objects (Herlihy & Wing, 1990)"
    url: https://cs.brown.edu/~mph/HerlihyW90/p463-herlihy.pdf
resources:
  - title: "Porcupine: a fast linearizability checker in Go"
    url: https://github.com/anishathalye/porcupine
    kind: tool
    note: "The Wing-and-Gong search with the same bitmask-and-memo trick you build here, hardened for real histories."
  - title: "Knossos: Jepsen's linearizability checker"
    url: https://github.com/jepsen-io/knossos
    kind: tool
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

The previous lesson ended on a precise claim: a history is linearizable exactly when **some** ordering
of the operations exists that respects real time and obeys the object's sequential rules. "Some
ordering exists" is a search, and a search is something you can write down and run. That is how
linearizability is checked in practice -- you do not reason about a running system's internals, you
record what went in and what came out, and you hand that recorded **history** to a checker that tries
to find one valid order. Jepsen's Knossos and Go's Porcupine do exactly this to catch real databases
violating the guarantees they advertise. In this lesson you build a small one for a register.

## A history is data

Record each operation as four things: which process issued it, what it was (a write of some value, or
a read), when the client **called** it, and when it **returned**. For a read we also record the value
the client observed, because that observation is what the history has to be able to explain.

```mermaid
flowchart LR
  O1["proc 0<br/>write(1)<br/>call 0, ret 10"]
  O2["proc 1<br/>read -> 1<br/>call 20, ret 30"]
  O3["proc 2<br/>read -> 0<br/>call 40, ret 50"]
  O1 --> O2 --> O3
```

The times need not be real wall-clock timestamps; all the checker uses is their **order**, so plain
integers from a logical counter are enough, which is a relief given how much this course has said
about untrustworthy clocks. What matters is the real-time precedence they encode: operation `a`
wholly precedes operation `b` when `a.ret < b.call`, meaning `a` had already returned before `b` was
even called. Those are the orderings real time forces; everything else is the checker's to choose.

## Which operation may go first

The search builds the linearization one operation at a time, from the front. At each step it must
decide which not-yet-placed operation is allowed to be the next one to take effect. The rule falls
straight out of real time:

> An operation may be linearized next if **no other pending operation wholly precedes it** -- that is,
> there is no still-unplaced operation that returned before this one was called.

If some pending operation `p` returned before operation `q` was called, then `p`'s point must come
before `q`'s, so `q` cannot be next while `p` is still waiting. But if nothing wholly precedes `q`,
then `q` is a legal candidate for the next point: either it does not overlap anything remaining, or it
overlaps the things it does not strictly follow, and the model is free to put it first. Usually several
operations are eligible at once, and the search has to try each of them, because the right choice
depends on what comes after.

```mermaid
flowchart TB
  S["pending operations"] --> P{"pick an eligible op:<br/>nothing pending<br/>wholly precedes it"}
  P --> M{"legal on the model?<br/>(a read must match<br/>the current value)"}
  M -->|yes| AP["apply it, mark it done,<br/>recurse on the rest"]
  M -->|no| BK["reject this choice"]
  AP --> D{"all done?"}
  D -->|yes| OK["history is linearizable"]
  D -->|no| P
  BK --> P
  P -->|no choice works| NO["backtrack / not linearizable"]
```

## The model, and why a read can be illegal

Picking an eligible operation is only half of each step. The other half is checking that it is **legal
on the model** -- a tiny simulator of the single copy the store is pretending to be. For a register the
model is one value. Applying a write is always legal: it sets the value to what was written. Applying
a read is legal only if the current model value equals the value the read actually returned; if the
register holds `1` and the read observed `0`, that placement is impossible and the branch dies. This
is where the backwards-read from the last lesson gets caught: by the time the checker is forced to
place `read -> 0`, the model already holds `1`, and no legal step can produce `0`.

## Build it

Make a library crate. The history is a `Vec<Op>`; the checker is a recursive search over a bitmask of
which operations are done, carrying the model's current value. Read it, then build and test it.

```rust
//! A linearizability checker for a single integer register, by the
//! Wing-and-Gong search: place operations one at a time from the front,
//! trying every operation that nothing forces to come later.

use std::collections::HashSet;

/// What an operation did. A read carries the value the client observed.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Kind {
    Write(i64),
    Read(i64),
}

/// One operation in the history: who ran it, what it was, and the interval
/// [call, ret] during which it was outstanding.
#[derive(Clone, Debug)]
pub struct Op {
    pub proc: usize,
    pub kind: Kind,
    pub call: u64,
    pub ret: u64,
}

/// Real-time precedence: `a` wholly precedes `b` when it returned before `b`
/// was called. These are the orderings the checker is not free to change.
pub fn precedes(a: &Op, b: &Op) -> bool {
    a.ret < b.call
}

/// Apply one operation to the model value, returning the new value, or `None`
/// if the operation is illegal here. A write always succeeds; a read is legal
/// only when the current value equals the value the read observed.
pub fn step(value: i64, kind: Kind) -> Option<i64> {
    match kind {
        Kind::Write(v) => Some(v),
        Kind::Read(v) => {
            if value == v {
                Some(value)
            } else {
                None
            }
        }
    }
}

/// Is `history` linearizable on a register that starts at `start`?
pub fn is_linearizable(history: &[Op], start: i64) -> bool {
    let mut seen: HashSet<(u64, i64)> = HashSet::new();
    search(history, 0, start, &mut seen)
}

/// `done` is a bitmask of placed operations; `value` is the model state.
fn search(h: &[Op], done: u64, value: i64, seen: &mut HashSet<(u64, i64)>) -> bool {
    let n = h.len();
    if done == (1u64 << n) - 1 {
        return true; // every operation placed: a full linearization exists
    }
    // If we have already explored this (placed-set, value) and it led nowhere,
    // do not explore it again. States only ever gain operations, so there are
    // no cycles and caching a dead end is sound.
    if !seen.insert((done, value)) {
        return false;
    }
    for i in 0..n {
        if done & (1 << i) != 0 {
            continue; // already placed
        }
        // Eligible only if no other still-pending op wholly precedes op i.
        let mut eligible = true;
        for j in 0..n {
            if j == i || done & (1 << j) != 0 {
                continue;
            }
            if precedes(&h[j], &h[i]) {
                eligible = false;
                break;
            }
        }
        if !eligible {
            continue;
        }
        if let Some(next) = step(value, h[i].kind) {
            if search(h, done | (1 << i), next, seen) {
                return true;
            }
        }
    }
    false
}
```

Three things carry the method. `precedes` is the only place real time enters: the search is otherwise
free to order operations any way it likes, and this one predicate is what stops it reordering two
operations whose order the clock already decided. `step` is the whole object specification in four
lines -- change those four lines and the same search checks a different data type (a queue, a set, a
counter), which is why real checkers take the model as a parameter. And the memo on `(done, value)` is
what makes it finish: without it the search is genuinely exponential, revisiting the same
placed-set-and-value through every permutation that reaches it; with it, each distinct state is
explored once, because a state that could not be completed before cannot be completed now.

Scaffold the crate and run its test. The test feeds a clearly linearizable history, then the
backwards-read history from the previous lesson, and checks the verdicts.

```console runnable
$ mkdir -p ~/lab/lincheck/src && cd ~/lab/lincheck
$ cat > Cargo.toml <<'EOF'
[package]
name = "lincheck"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
use std::collections::HashSet;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Kind { Write(i64), Read(i64) }

#[derive(Clone, Debug)]
pub struct Op { pub proc: usize, pub kind: Kind, pub call: u64, pub ret: u64 }

pub fn precedes(a: &Op, b: &Op) -> bool { a.ret < b.call }

pub fn step(value: i64, kind: Kind) -> Option<i64> {
    match kind {
        Kind::Write(v) => Some(v),
        Kind::Read(v) => if value == v { Some(value) } else { None },
    }
}

pub fn is_linearizable(history: &[Op], start: i64) -> bool {
    let mut seen: HashSet<(u64, i64)> = HashSet::new();
    search(history, 0, start, &mut seen)
}

fn search(h: &[Op], done: u64, value: i64, seen: &mut HashSet<(u64, i64)>) -> bool {
    let n = h.len();
    if done == (1u64 << n) - 1 { return true; }
    if !seen.insert((done, value)) { return false; }
    for i in 0..n {
        if done & (1 << i) != 0 { continue; }
        let mut eligible = true;
        for j in 0..n {
            if j == i || done & (1 << j) != 0 { continue; }
            if precedes(&h[j], &h[i]) { eligible = false; break; }
        }
        if !eligible { continue; }
        if let Some(next) = step(value, h[i].kind) {
            if search(h, done | (1 << i), next, seen) { return true; }
        }
    }
    false
}

#[cfg(test)]
mod tests {
    use super::*;

    fn op(proc: usize, kind: Kind, call: u64, ret: u64) -> Op { Op { proc, kind, call, ret } }

    #[test]
    fn accepts_a_good_history() {
        // write(1) returns, then read->1, then read->1: one clean order.
        let h = vec![
            op(0, Kind::Write(1), 0, 10),
            op(1, Kind::Read(1), 20, 30),
            op(2, Kind::Read(1), 40, 50),
        ];
        assert!(is_linearizable(&h, 0));
    }

    #[test]
    fn rejects_the_backwards_read() {
        // write(1) returns, read->1 returns, then a later read->0: impossible.
        let h = vec![
            op(0, Kind::Write(1), 0, 10),
            op(1, Kind::Read(1), 20, 30),
            op(2, Kind::Read(0), 40, 50),
        ];
        assert!(!is_linearizable(&h, 0));
    }

    #[test]
    fn concurrency_gives_freedom() {
        // write(1) and write(2) overlap; a later read sees 2. The checker is
        // free to order the two writes so that 2 is last, so this is fine.
        let h = vec![
            op(0, Kind::Write(1), 0, 20),
            op(1, Kind::Write(2), 5, 25),
            op(2, Kind::Read(2), 30, 40),
        ];
        assert!(is_linearizable(&h, 0));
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

The middle test is the one from the last lesson; the checker rejects it for the reason you worked out
by hand. The third test is worth a second look: two writes overlap in real time, so the model may put
them in either order, and because a later read observed `2`, the search chooses the order that ends on
`2` and succeeds. That is the freedom overlapping operations buy -- and the reason a history with a lot
of concurrency is slow to check, because there are many orders to try.

## Why it is hard, and what real checkers add

The worst case of this search is exponential in the number of overlapping operations: every way of
interleaving concurrent operations is a branch. The memo collapses branches that reach the same
`(placed-set, value)`, which is why histories with modest concurrency finish quickly, but a history
with hundreds of simultaneous operations can still blow up. Real checkers earn their speed with a few
more moves you should know exist: they **partition** the history by key and check each key's
sub-history independently (linearizability is compositional -- the whole is linearizable iff every
object is), they linearize from both ends to prune faster, and they throw away operations that are
provably placeable as soon as nothing overlaps them. The core, though, is the search you just wrote:
pick an operation nothing forces later, try it on a model, recurse, remember the dead ends.

```quiz
id: tl-eligible
question: "During the search, which not-yet-placed operation is allowed to be linearized next?"
options:
  - text: "Any one that no other still-pending operation wholly precedes -- no unplaced operation returned before this one was called"
    correct: true
  - text: "The one with the earliest call time, always"
    correct: false
  - text: "The one with the earliest return time, always"
    correct: false
  - text: "Any one whose interval does not overlap any other operation at all"
    correct: false
explain: "Real time forces an order only between operations where one wholly precedes the other (a.ret < b.call). So an operation is a legal next choice exactly when nothing still pending wholly precedes it. Several operations are usually eligible at once, and the search must try each, because the right pick depends on later operations -- which is why a fixed rule like earliest-call or earliest-return is not enough, and why operations that overlap nothing are a special case rather than the whole condition."
```

```quiz
id: tl-step
question: "The model for a register returns None (illegal) in one case. Which, and why does it catch non-linearizable histories?"
options:
  - text: "A read is illegal when the current model value does not equal the value the read observed; the backwards-read dies because by the time read->0 must be placed, the model already holds 1"
    correct: true
  - text: "A write is illegal when it writes a value smaller than the current one, enforcing monotonic values"
    correct: false
  - text: "A read is illegal when two reads observe the same value, which would be a duplicate"
    correct: false
  - text: "A write is illegal when it overlaps a read, since the read's result would be ambiguous"
    correct: false
explain: "A write always succeeds and sets the value. A read is the only operation that can be contradicted: it is legal only if the value it observed matches what the model currently holds. That single check is where the object's semantics live. In the backwards-read history, every order is forced to place write(1) and read->1 before read->0, so the model holds 1 when read->0 comes up, step returns None, every branch dies, and the checker correctly reports not linearizable."
```

```quiz
id: tl-memo
question: "The search memoises on the pair (done-bitmask, model-value). What does that buy, and why is it correct?"
options:
  - text: "It turns a would-be exponential search tractable by exploring each distinct (placed-set, value) state once; it is sound because states only gain operations, so there are no cycles and a state that could not be completed before cannot be completed now"
    correct: true
  - text: "It makes the search faster by caching the answer for the whole history so repeated runs are instant"
    correct: false
  - text: "It is required for correctness; without it the search would return wrong answers"
    correct: false
  - text: "It lets the checker skip the real-time precedence check on operations it has seen"
    correct: false
explain: "Many different interleavings reach the same placed-set with the same model value, and from that point on the remaining problem is identical, so there is no reason to re-explore it. Because done only ever grows, the state space is a DAG with no cycles, and a dead state stays dead -- caching the failure is sound. Without the memo the search is still correct, just exponential. The cache is per-run over sub-states, not a cache of whole histories, and it does not touch the precedence rule."
```

## Practice

```task
id: xtl-complete-the-checker
title: "Finish the linearizability checker"
goal: |
  The crate at `/home/learner/lab/lincheck-task` is the register checker. The search in
  `is_linearizable` is written for you. Two helpers it depends on are stubbed with `todo!()`:

  - `precedes(a, b)` must return whether operation `a` wholly precedes `b` in real time -- that is,
    `a` returned before `b` was called. This is the only place real-time order enters the search, and
    it decides which operations are eligible to be placed next.
  - `step(value, kind)` must apply one operation to the model register and return the new value, or
    `None` if the operation is illegal. A `Write(v)` always succeeds and makes the value `v`. A
    `Read(v)` is legal only when the current `value` equals `v`; otherwise return `None`.

  Implement both so the search accepts a linearizable history and rejects the backwards-read. When you
  are done, `cargo test` must pass.
folder: /home/learner/lab/lincheck-task
setup: |
  if [ ! -e /home/learner/lab/lincheck-task/Cargo.toml ]; then
    mkdir -p /home/learner/lab/lincheck-task/src
    cd /home/learner/lab/lincheck-task
    printf '[package]\nname = "lincheck"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  use std::collections::HashSet;

  #[derive(Clone, Copy, Debug, PartialEq)]
  pub enum Kind { Write(i64), Read(i64) }

  #[derive(Clone, Debug)]
  pub struct Op { pub proc: usize, pub kind: Kind, pub call: u64, pub ret: u64 }

  pub fn precedes(a: &Op, b: &Op) -> bool {
      todo!("return true when a returned before b was called: a.ret < b.call")
  }

  pub fn step(value: i64, kind: Kind) -> Option<i64> {
      todo!("Write(v) -> Some(v); Read(v) -> Some(value) if value == v else None")
  }

  pub fn is_linearizable(history: &[Op], start: i64) -> bool {
      let mut seen: HashSet<(u64, i64)> = HashSet::new();
      search(history, 0, start, &mut seen)
  }

  fn search(h: &[Op], done: u64, value: i64, seen: &mut HashSet<(u64, i64)>) -> bool {
      let n = h.len();
      if done == (1u64 << n) - 1 { return true; }
      if !seen.insert((done, value)) { return false; }
      for i in 0..n {
          if done & (1 << i) != 0 { continue; }
          let mut eligible = true;
          for j in 0..n {
              if j == i || done & (1 << j) != 0 { continue; }
              if precedes(&h[j], &h[i]) { eligible = false; break; }
          }
          if !eligible { continue; }
          if let Some(next) = step(value, h[i].kind) {
              if search(h, done | (1 << i), next, seen) { return true; }
          }
      }
      false
  }
  RS
  fi
hints:
  - "precedes is one comparison: a.ret < b.call."
  - "step matches on kind: Kind::Write(v) => Some(v); Kind::Read(v) => if value == v { Some(value) } else { None }."
  - "Do not change search; the whole task is the two helpers it calls."
checks:
  - name: "the checker accepts a good history and rejects the backwards read"
    run: |
      sy-test /home/learner/lab/lincheck-task <<'RS'
      use lincheck::{is_linearizable, Kind, Op};

      fn op(proc: usize, kind: Kind, call: u64, ret: u64) -> Op { Op { proc, kind, call, ret } }

      #[test]
      fn good_history_is_linearizable() {
          let h = vec![
              op(0, Kind::Write(1), 0, 10),
              op(1, Kind::Read(1), 20, 30),
              op(2, Kind::Read(1), 40, 50),
          ];
          assert!(is_linearizable(&h, 0));
      }

      #[test]
      fn backwards_read_is_not() {
          let h = vec![
              op(0, Kind::Write(1), 0, 10),
              op(1, Kind::Read(1), 20, 30),
              op(2, Kind::Read(0), 40, 50),
          ];
          assert!(!is_linearizable(&h, 0));
      }

      #[test]
      fn overlapping_writes_allow_either_order() {
          let h = vec![
              op(0, Kind::Write(1), 0, 20),
              op(1, Kind::Write(2), 5, 25),
              op(2, Kind::Read(2), 30, 40),
          ];
          assert!(is_linearizable(&h, 0));
      }
      RS
    expect: ok
    timeout: 180
  - name: "the stubs are gone"
    run: |
      cd /home/learner/lab/lincheck-task
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED; else echo DONE; fi
    expect: DONE
solution: |
  cd /home/learner/lab/lincheck-task
  cat > src/lib.rs <<'RS'
  use std::collections::HashSet;

  #[derive(Clone, Copy, Debug, PartialEq)]
  pub enum Kind { Write(i64), Read(i64) }

  #[derive(Clone, Debug)]
  pub struct Op { pub proc: usize, pub kind: Kind, pub call: u64, pub ret: u64 }

  pub fn precedes(a: &Op, b: &Op) -> bool { a.ret < b.call }

  pub fn step(value: i64, kind: Kind) -> Option<i64> {
      match kind {
          Kind::Write(v) => Some(v),
          Kind::Read(v) => if value == v { Some(value) } else { None },
      }
  }

  pub fn is_linearizable(history: &[Op], start: i64) -> bool {
      let mut seen: HashSet<(u64, i64)> = HashSet::new();
      search(history, 0, start, &mut seen)
  }

  fn search(h: &[Op], done: u64, value: i64, seen: &mut HashSet<(u64, i64)>) -> bool {
      let n = h.len();
      if done == (1u64 << n) - 1 { return true; }
      if !seen.insert((done, value)) { return false; }
      for i in 0..n {
          if done & (1 << i) != 0 { continue; }
          let mut eligible = true;
          for j in 0..n {
              if j == i || done & (1 << j) != 0 { continue; }
              if precedes(&h[j], &h[i]) { eligible = false; break; }
          }
          if !eligible { continue; }
          if let Some(next) = step(value, h[i].kind) {
              if search(h, done | (1 << i), next, seen) { return true; }
          }
      }
      false
  }
  RS
  cargo test -q
```

You now have the tool the next lesson's claim rests on: a way to take what a store actually did and
decide, mechanically, whether it kept the single-copy promise. The last lesson of the module stops
asking whether a store *is* linearizable and asks what it *costs* -- by cutting the network under a
real linearizable store and watching it choose between the promise and staying up.
