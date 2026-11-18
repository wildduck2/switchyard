---
id: the-operator-and-its-state
title: "The operator and its state"
summary: "A stream operator is a long-lived function that sees one record at a time and never gets to the end, so it cannot recompute an answer from scratch the way a batch job does. The answer has to live in the operator, as state it carries between records. This lesson builds the first piece of a windowed aggregation operator in Rust: it folds each record into a per-key, per-window accumulator and keeps that state in a sorted map, so that later lessons can close windows in time order. You build it, feed it a stream, and see why the state only ever grows until something is allowed to retire a window."
minutes: 32
objectives:
  - "Explain why a stream operator keeps state between records instead of recomputing from the whole input"
  - "Represent per-key, per-window state as a map from a (key, window-start) pair to an accumulator"
  - "Implement a tumbling-window assignment and fold each record into its window's accumulator in Rust"
  - "Say why the state is kept in key-and-time order and what that buys the lessons that follow"
  - "Name the problem this operator does not yet solve: the state grows without bound until a window can retire"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 11: Stream Processing"
    url: https://dataintensive.net/
  - title: "The Dataflow Model (Akidau et al., VLDB 2015)"
    url: https://www.vldb.org/pvldb/vol8/p1792-Akidau.pdf
resources:
  - title: "Streaming Systems (Akidau, Chernyak, Lax)"
    url: https://www.oreilly.com/library/view/streaming-systems/9781491983867/
    kind: book
    note: "Chapters 1-2 on stateful stream processing and windowing, the spine of this module."
---

A batch job has a luxury it never thinks about: an end. It reads a finite input, and when the last
record goes by it has seen everything, so it can produce the answer and stop. Every operation you
learned on bounded data -- a group-by, a join, a count -- is defined over the whole input, and the
runtime is free to recompute it from the raw data whenever it likes.

A stream operator has no end. Records arrive one at a time, forever, and there is no last one that
tells the operator it is now safe to answer. So the question "how many events per minute" cannot be
answered by looking at the whole input, because the whole input never finishes arriving. The only way
to answer it is to carry a running answer *inside the operator* and update it as each record goes by.
That running answer is **state**, and keeping it correctly is most of what stream processing is.

This module builds a windowed aggregation operator in Rust, the kind that sits at the heart of Flink,
Kafka Streams, Spark Structured Streaming and Dataflow. We build it in three steps. This lesson builds
the state: the operator folds each record into a per-window accumulator and holds it. The next lesson
adds the clock -- windows and watermarks -- so a window can know when it is finished. The last lesson
emits results and copes with records that arrive late. By the end you have a small operator that does
the real thing the big engines do, with every decision in your hands.

## An operator is a function that remembers

Picture the operator as a box the stream flows through. One record goes in; the box updates something
it is holding; nothing or a result comes out. The box is never restarted and never sees the input
twice.

```mermaid
flowchart LR
  S["Unbounded stream<br/>(k, t, v) ..."] --> OP["Operator<br/>holds per-window state"]
  OP --> ST[("per-window<br/>accumulators")]
  OP --> R["Results<br/>(emitted later)"]
  ST -. read and update .-> OP
```

The contrast with batch is the whole point. A batch `GROUP BY minute` reads every row and builds the
groups at the end. A streaming operator cannot wait for the end, so it keeps the groups as it goes:
when a record for 10:03 arrives, it finds the accumulator for 10:03 and adds one. The accumulator *is*
the answer-so-far. If the operator lost its state, it could not recover the answer, because the records
that built it have already flowed past and are gone.

This is why state is a first-class concern in every stream engine, and why the later module on
checkpointing exists at all: the operator's correctness is the state it holds, so making that state
survive a crash is making the answer survive a crash. We are not there yet. First we have to hold the
state at all.

## Windows give the unbounded stream an edge

"How many events, ever" is a number that only grows and is rarely what anyone wants. The useful
questions put a boundary on time: events *per minute*, average latency *over the last five minutes*,
a count *per hour*. A **window** is that boundary -- a slice of the time axis that an aggregation is
computed over. This lesson uses the simplest kind, a **tumbling window**: fixed width, non-overlapping,
back to back, so every record falls in exactly one window.

A record carries an **event time** -- the instant the event actually happened, stamped at the source,
not the instant our operator happened to see it. (The difference between those two clocks is the whole
subject of the event-time module, and it governs the next lesson. Here, take the event time as given on
the record.) Assigning a record to a tumbling window of width `size` is pure arithmetic: round the
event time down to the nearest multiple of `size`.

```mermaid
flowchart TB
  R["record event_time = 2 471 ms"] --> C["window_start = t - (t mod size)"]
  C --> W["size = 1000 -> window [2000, 3000)"]
  W --> A["fold into accumulator for (key, 2000)"]
```

So the state is not one accumulator, it is a grid: one accumulator per key, per window. We key the
state on the pair `(key, window_start)`. When a record arrives we compute its window start, look up the
accumulator for its `(key, window_start)`, and fold the record in -- here, bump a count and add to a
sum. Two records with the same key in the same window share an accumulator; the same key in a different
window gets a different one; a different key never collides.

## Build it

Make a small library crate. The accumulator is a count and a sum. The state is a `BTreeMap` keyed on
`(String, i64)` -- the key and the window start. We reach for `BTreeMap` rather than `HashMap` on
purpose: it keeps its entries in key-then-time order, and the next lesson will want to walk windows in
time order to close the oldest ones first. Ordering we get for free now is work we do not do later.

```rust
//! A windowed stream operator -- step 1: the operator and its per-window state.

use std::collections::BTreeMap;

/// One record arriving on the stream.
#[derive(Clone, Debug)]
pub struct Record {
    pub key: String,
    pub event_time: i64, // milliseconds since an arbitrary epoch
    pub value: i64,
}

/// What a window accumulates while it is open.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Acc {
    pub count: i64,
    pub sum: i64,
}

/// A tumbling-window aggregation over a single input stream.
///
/// Windows are fixed width, non-overlapping and aligned to 0, so every
/// record falls in exactly one window.
pub struct WindowOperator {
    size: i64,
    // (key, window_start) -> accumulator
    state: BTreeMap<(String, i64), Acc>,
}

impl WindowOperator {
    pub fn new(size: i64) -> WindowOperator {
        assert!(size > 0, "window size must be positive");
        WindowOperator { size, state: BTreeMap::new() }
    }

    /// The start of the tumbling window a timestamp falls in.
    pub fn window_start(&self, t: i64) -> i64 {
        t - t.rem_euclid(self.size)
    }

    /// Fold one record into its window's accumulator, creating it if new.
    pub fn process(&mut self, rec: &Record) {
        let ws = self.window_start(rec.event_time);
        let acc = self.state.entry((rec.key.clone(), ws)).or_default();
        acc.count += 1;
        acc.sum += rec.value;
    }

    /// The accumulator for one key's window, if any state is held for it.
    pub fn get(&self, key: &str, window_start: i64) -> Option<Acc> {
        self.state.get(&(key.to_string(), window_start)).copied()
    }

    /// How many (key, window) accumulators are currently held.
    pub fn open_windows(&self) -> usize {
        self.state.len()
    }

    /// The configured window width.
    pub fn window_size(&self) -> i64 {
        self.size
    }
}
```

A couple of decisions worth naming. `rem_euclid` is used instead of `%` so the arithmetic is still
correct if an event time is ever negative -- `%` in Rust can return a negative remainder, which would
put a record in the wrong window; `rem_euclid` always returns a non-negative one. The accumulator is a
`count` and a `sum` because those two give you a count, a total and a mean, which covers most of what a
window aggregation is asked for, and they are trivially mergeable, which matters the moment you want to
parallelise. And `process` takes `&mut self` and returns nothing: folding a record is a side effect on
the operator's state, which is exactly the shape of a real operator's hot path.

Now scaffold it and feed it a stream. The test puts two keys through a few windows and reads the
accumulators back.

```console runnable
$ mkdir -p ~/lab/winop-demo/src && cd ~/lab/winop-demo
$ cat > Cargo.toml <<'EOF'
[package]
name = "winop"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
use std::collections::BTreeMap;

#[derive(Clone, Debug)]
pub struct Record { pub key: String, pub event_time: i64, pub value: i64 }

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Acc { pub count: i64, pub sum: i64 }

pub struct WindowOperator {
    size: i64,
    state: BTreeMap<(String, i64), Acc>,
}

impl WindowOperator {
    pub fn new(size: i64) -> WindowOperator {
        assert!(size > 0, "window size must be positive");
        WindowOperator { size, state: BTreeMap::new() }
    }
    pub fn window_start(&self, t: i64) -> i64 { t - t.rem_euclid(self.size) }
    pub fn process(&mut self, rec: &Record) {
        let ws = self.window_start(rec.event_time);
        let acc = self.state.entry((rec.key.clone(), ws)).or_default();
        acc.count += 1;
        acc.sum += rec.value;
    }
    pub fn get(&self, key: &str, window_start: i64) -> Option<Acc> {
        self.state.get(&(key.to_string(), window_start)).copied()
    }
    pub fn open_windows(&self) -> usize { self.state.len() }
    pub fn window_size(&self) -> i64 { self.size }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn folds_per_key_per_window() {
        let mut op = WindowOperator::new(1000);
        op.process(&Record { key: "a".into(), event_time: 100,  value: 5 });
        op.process(&Record { key: "a".into(), event_time: 900,  value: 5 }); // same window [0,1000)
        op.process(&Record { key: "a".into(), event_time: 1200, value: 7 }); // window [1000,2000)
        op.process(&Record { key: "b".into(), event_time: 100,  value: 1 }); // different key
        assert_eq!(op.get("a", 0),    Some(Acc { count: 2, sum: 10 }));
        assert_eq!(op.get("a", 1000), Some(Acc { count: 1, sum: 7 }));
        assert_eq!(op.get("b", 0),    Some(Acc { count: 1, sum: 1 }));
        assert_eq!(op.get("a", 2000), None);
        assert_eq!(op.open_windows(), 3); // (a,0) (a,1000) (b,0)
    }
}
EOF
$ cargo test -q

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

Three records for key `a` land in two windows, a fourth for key `b` opens a third accumulator, and
`open_windows()` reports three distinct `(key, window)` cells. That is the per-window state, built
incrementally, one record at a time, with nothing recomputed.

## The problem we have just created

Run that operator on a real stream for a day and `open_windows()` climbs forever. Every new window ever
touched gets an accumulator, and nothing takes one away. The state is correct and unbounded, which is
the same shape of problem the write-ahead log had before the LSM store learned to flush: a thing that
only grows is a thing that eventually fills memory and never finishes recovering.

The fix is not to throw accumulators away at random -- that would corrupt the answer. The fix is to know
when a window is *finished*: when no more records that belong to it will ever arrive, so its
accumulator is the final answer and can be emitted and dropped. But "no more records will arrive for
window [10:03, 10:04)" is a statement about the future of an unbounded stream, and nothing in this
lesson can make it. That statement is exactly what a **watermark** is, and building one -- deciding when
a window may close -- is the next lesson.

```quiz
id: op-why-state
question: "Why must a streaming aggregation operator keep state between records, when a batch job computing the same aggregation does not?"
options:
  - text: "The stream is unbounded, so the operator never sees a last record and cannot recompute the answer from the whole input; it must carry a running answer and update it per record"
    correct: true
  - text: "Streaming hardware has less memory than batch hardware, so the operator compresses the input into state to fit"
    correct: false
  - text: "Batch jobs are stateless by definition, so any stateful computation is by definition streaming"
    correct: false
  - text: "The operator keeps state only to make reads faster; it could recompute from the input at any time if it chose to"
    correct: false
explain: "A batch job reads a finite input and computes the answer once it has seen all of it. A stream never finishes arriving, so there is no moment at which the whole input is available to compute over. The operator's only option is to maintain the answer incrementally as state and update it as each record goes by. The records that built the state have already flowed past, so the state is the answer -- losing it loses the answer, which is why durability of operator state is a whole topic of its own."
```

```quiz
id: op-window-key
question: "The operator keys its state on the pair (key, window_start) rather than on the key alone. What does that buy?"
options:
  - text: "The same key in different windows gets independent accumulators, so a per-window aggregation keeps one running result per window instead of mixing all of a key's events together"
    correct: true
  - text: "It halves memory use, because two keys can share one accumulator"
    correct: false
  - text: "It lets the operator skip the window_start arithmetic, since the key already encodes the window"
    correct: false
  - text: "It makes the BTreeMap behave like a HashMap, which is faster for lookups"
    correct: false
explain: "A windowed aggregation is per key and per window: the count of events for key a in [0,1000) is a different number from the count for a in [1000,2000). Keying on the pair gives each of those its own accumulator, while still keeping different keys apart. Keying on the key alone would collapse all of a key's windows into one running total, which is a different (and usually useless) question."
```

```quiz
id: op-btreemap
question: "Why hold the per-window state in a BTreeMap keyed on (key, window_start) rather than a HashMap?"
options:
  - text: "A BTreeMap keeps entries in key-then-window-start order, so the next lesson can walk windows in time order and close the oldest ones first without re-sorting"
    correct: true
  - text: "A HashMap cannot use a tuple as a key, so a BTreeMap is required"
    correct: false
  - text: "A BTreeMap uses less memory per entry than a HashMap in all cases"
    correct: false
  - text: "A HashMap would lose entries when it rehashes, corrupting the state"
    correct: false
explain: "Both maps can key on a tuple and both are correct for folding records. The reason to pay for the ordered map is that closing windows is inherently a time-ordered operation: when a watermark advances, you want the windows whose end is now in the past, which are a contiguous low slice of the ordered keys. Keeping the state ordered as it is built means that slice is already sorted; a HashMap would force a sort every time the watermark moved."
```

## Practice

```task
id: xw-fold-per-window
title: "Fold each record into its window"
goal: |
  The crate at `/home/learner/lab/winop/operator` is the first step of a windowed stream operator. Its
  `WindowOperator` holds per-window state in a `BTreeMap` keyed on `(key, window_start)`, and the
  `new`, `get`, `open_windows` and `window_size` methods are written. Two methods are stubbed with
  `todo!()`: `window_start` and `process`.

  Implement both:

  - `window_start(t)` returns the start of the tumbling window that timestamp `t` falls in: `t` rounded
    down to the nearest multiple of `self.size`. Use `rem_euclid` so a negative `t` still lands in the
    right window.
  - `process(rec)` computes the record's window start, finds (or creates) the accumulator for
    `(rec.key, window_start)`, adds 1 to its `count` and `rec.value` to its `sum`.

  When you are done, `cargo test` must pass, including the test that folds two keys across three
  windows and reads the accumulators back.
folder: /home/learner/lab/winop/operator
setup: |
  mkdir -p /home/learner/lab/winop/operator/src
  cd /home/learner/lab/winop/operator
  printf '[package]\nname = "winop"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
  cat > src/lib.rs <<'RS'
  use std::collections::BTreeMap;

  #[derive(Clone, Debug)]
  pub struct Record { pub key: String, pub event_time: i64, pub value: i64 }

  #[derive(Clone, Copy, Debug, Default, PartialEq)]
  pub struct Acc { pub count: i64, pub sum: i64 }

  pub struct WindowOperator {
      size: i64,
      state: BTreeMap<(String, i64), Acc>,
  }

  impl WindowOperator {
      pub fn new(size: i64) -> WindowOperator {
          assert!(size > 0, "window size must be positive");
          WindowOperator { size, state: BTreeMap::new() }
      }

      pub fn window_start(&self, _t: i64) -> i64 {
          todo!("round t down to the nearest multiple of self.size using rem_euclid")
      }

      pub fn process(&mut self, _rec: &Record) {
          todo!("find or create the accumulator for (key, window_start) and fold the record in")
      }

      pub fn get(&self, key: &str, window_start: i64) -> Option<Acc> {
          self.state.get(&(key.to_string(), window_start)).copied()
      }
      pub fn open_windows(&self) -> usize { self.state.len() }
      pub fn window_size(&self) -> i64 { self.size }
  }
  RS
hints:
  - "window_start: `t - t.rem_euclid(self.size)` rounds down to a window boundary and is correct for negative t."
  - "process: `let ws = self.window_start(rec.event_time);` then `let acc = self.state.entry((rec.key.clone(), ws)).or_default();`."
  - "or_default() gives you an `&mut Acc` you can mutate: `acc.count += 1; acc.sum += rec.value;`."
checks:
  - name: "window_start and process fold records into the right per-window accumulators"
    run: |
        sy-test /home/learner/lab/winop/operator <<'RS'
        use winop::{WindowOperator, Record, Acc};

        #[test]
        fn window_start_rounds_down() {
            let op = WindowOperator::new(1000);
            assert_eq!(op.window_start(0), 0);
            assert_eq!(op.window_start(999), 0);
            assert_eq!(op.window_start(1000), 1000);
            assert_eq!(op.window_start(2471), 2000);
        }

        #[test]
        fn folds_per_key_per_window() {
            let mut op = WindowOperator::new(1000);
            op.process(&Record { key: "a".into(), event_time: 100,  value: 5 });
            op.process(&Record { key: "a".into(), event_time: 900,  value: 5 });
            op.process(&Record { key: "a".into(), event_time: 1200, value: 7 });
            op.process(&Record { key: "b".into(), event_time: 100,  value: 1 });
            assert_eq!(op.get("a", 0),    Some(Acc { count: 2, sum: 10 }));
            assert_eq!(op.get("a", 1000), Some(Acc { count: 1, sum: 7 }));
            assert_eq!(op.get("b", 0),    Some(Acc { count: 1, sum: 1 }));
            assert_eq!(op.get("a", 2000), None);
            assert_eq!(op.open_windows(), 3);
        }
        RS
    expect: ok
    timeout: 180
  - name: "the stubs are gone"
    run: |
      cd /home/learner/lab/winop/operator
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED; else echo DONE; fi
    expect: DONE
solution: |
  cd /home/learner/lab/winop/operator
  cat > src/lib.rs <<'RS'
  use std::collections::BTreeMap;

  #[derive(Clone, Debug)]
  pub struct Record { pub key: String, pub event_time: i64, pub value: i64 }

  #[derive(Clone, Copy, Debug, Default, PartialEq)]
  pub struct Acc { pub count: i64, pub sum: i64 }

  pub struct WindowOperator {
      size: i64,
      state: BTreeMap<(String, i64), Acc>,
  }

  impl WindowOperator {
      pub fn new(size: i64) -> WindowOperator {
          assert!(size > 0, "window size must be positive");
          WindowOperator { size, state: BTreeMap::new() }
      }

      pub fn window_start(&self, t: i64) -> i64 {
          t - t.rem_euclid(self.size)
      }

      pub fn process(&mut self, rec: &Record) {
          let ws = self.window_start(rec.event_time);
          let acc = self.state.entry((rec.key.clone(), ws)).or_default();
          acc.count += 1;
          acc.sum += rec.value;
      }

      pub fn get(&self, key: &str, window_start: i64) -> Option<Acc> {
          self.state.get(&(key.to_string(), window_start)).copied()
      }
      pub fn open_windows(&self) -> usize { self.state.len() }
      pub fn window_size(&self) -> i64 { self.size }
  }
  RS
  cargo test -q
```

You have the first piece: an operator that turns an unbounded stream into a grid of per-key,
per-window accumulators, built incrementally and held in time order. It is correct and it never
forgets, which is the problem. The next lesson gives it a clock -- a watermark -- so it can decide when
a window is finished and let it go.
