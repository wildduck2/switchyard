---
id: windows-and-watermarks-in-rust
title: "Windows and watermarks"
summary: "The operator from the last lesson accumulates windows forever because it has no way to know when a window is done. A watermark is that knowledge: a monotonic belief about how far event time has advanced, which says every record up to this instant has arrived. This lesson wires a watermark into the operator, closes each window the moment the watermark passes its end, emits the window's final accumulator, and drops its state. You feed the operator a stream, step the watermark, and watch windows fire in time order and the state stop growing."
minutes: 34
objectives:
  - "Define a watermark as a monotonic lower bound on the event time still to come, and why it must only move forward"
  - "Decide when a tumbling window is complete: when the watermark reaches or passes the window end"
  - "Implement advance_watermark so it fires and retires every window the watermark has passed, in time order"
  - "Drop a record whose window has already closed, and see why that is the crude version late data will refine"
  - "Prove the operator's state stops growing once windows close, unlike the step-1 operator"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 11: Stream Processing"
    url: https://dataintensive.net/
  - title: "The Dataflow Model (Akidau et al., VLDB 2015)"
    url: https://www.vldb.org/pvldb/vol8/p1792-Akidau.pdf
resources:
  - title: "Streaming Systems (Akidau, Chernyak, Lax)"
    url: https://www.oreilly.com/library/view/streaming-systems/9781491983867/
    kind: book
    note: "Chapter 3 on watermarks: what they promise, how they are generated, and why they are heuristic."
---

The operator you built holds a grid of accumulators and never lets one go, because it has no answer to
one question: *is this window finished?* Until that question can be answered, a window's accumulator is
never final -- another record for it might still arrive -- so it can never be emitted and never dropped,
and the state grows without bound. This lesson gives the operator the one thing it needs to answer the
question: a clock made of the data itself.

That clock is the **watermark**. It is the single most important idea in stream processing and the one
most worth getting exactly right, so we build it from its definition rather than from a picture.

## What a watermark actually claims

A watermark is a value on the event-time axis, and it is a *promise* about the future of the stream:

> Watermark W means: every record with event time less than W has already arrived. No record you see
> from now on will have an event time below W.

That is a strong claim, and notice what kind of claim it is -- a statement about what will *not* happen,
made on an unbounded stream where the future is unknown. The system cannot prove it. It computes the
watermark as a heuristic, usually "the largest event time I have seen, minus a slack for how out of
order I expect the stream to be." The slack is a bet: too small and records routinely arrive below the
watermark (that is late data, the next lesson's subject); too large and every window closes later than
it had to, adding latency to every result. There is no setting that is both tight and safe, which is
why late data is not an edge case but a permanent feature of the model.

Two properties make a watermark usable:

- It is **monotonic**: it only ever moves forward. A watermark that went backwards would un-close a
  window that had already been declared finished, which is incoherent -- you cannot promise "everything
  before 10:05 has arrived" and later weaken it to "everything before 10:04". Our code enforces this by
  ignoring any attempt to move it back.
- It is **separate from the data**: the watermark arrives as its own signal, interleaved with records.
  Advancing the watermark is a distinct event from processing a record, which is why our operator gets a
  method of its own for it.

```mermaid
flowchart LR
  R1["rec t=2"] --> OP
  R2["rec t=4"] --> OP
  WM["watermark -> 10"] --> OP
  OP["Operator"] --> D{"window end<br/>&le; watermark?"}
  D -->|yes| F["fire: emit final accumulator,<br/>drop the window state"]
  D -->|no| K["keep the window open"]
```

## When is a tumbling window done?

A tumbling window covers the half-open interval `[window_start, window_start + size)` -- event times
from the start up to, but not including, the end. The last instant a record could legitimately carry
and still belong to the window is `window_end - 1`. So the window is complete exactly when the
watermark has reached or passed `window_end`:

> Window `[ws, ws + size)` is complete when `watermark >= ws + size`.

At that moment the watermark promises that no record below `ws + size` is still coming, which is
precisely the promise that nothing can change this window's accumulator any more. The accumulator is
final. The operator **fires** the window -- emits its result -- and drops its state, because a finished
window kept in memory is just a leak.

Advancing the watermark is therefore a batch operation, not a per-record one: one watermark step can
complete several windows at once (imagine the stream was quiet and then the watermark jumped forward).
The operator must fire *all* windows whose end the new watermark has passed, and -- this matters -- in
time order, oldest first, because downstream consumers expect window results to come out roughly in the
order the windows occurred.

## Build it

We extend the operator with a `watermark` field and an `advance_watermark` method that returns the
windows it fired. A fired window carries its key, its bounds and its final accumulator.

```rust
//! A windowed stream operator -- step 2: windows and watermarks.

use std::collections::BTreeMap;

#[derive(Clone, Debug)]
pub struct Record {
    pub key: String,
    pub event_time: i64,
    pub value: i64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Acc {
    pub count: i64,
    pub sum: i64,
}

/// A window that has fired: its final accumulator and the bounds it covered.
#[derive(Clone, Debug, PartialEq)]
pub struct Fired {
    pub key: String,
    pub window_start: i64,
    pub window_end: i64,
    pub acc: Acc,
}

pub struct WindowOperator {
    size: i64,
    watermark: i64,
    state: BTreeMap<(String, i64), Acc>,
}

impl WindowOperator {
    pub fn new(size: i64) -> WindowOperator {
        assert!(size > 0, "window size must be positive");
        WindowOperator { size, watermark: i64::MIN, state: BTreeMap::new() }
    }

    pub fn window_start(&self, t: i64) -> i64 {
        t - t.rem_euclid(self.size)
    }

    pub fn watermark(&self) -> i64 {
        self.watermark
    }

    /// Fold a record into its window. A record whose window has already
    /// closed (its end is at or below the watermark) is dropped: there is
    /// nowhere correct to put it yet. The next lesson refines this.
    /// Returns true if the record was accumulated, false if dropped.
    pub fn process(&mut self, rec: &Record) -> bool {
        let ws = self.window_start(rec.event_time);
        if ws + self.size <= self.watermark {
            return false; // window already fired and retired
        }
        let acc = self.state.entry((rec.key.clone(), ws)).or_default();
        acc.count += 1;
        acc.sum += rec.value;
        true
    }

    /// Move the watermark forward to `wm`, fire every window the watermark
    /// has now passed, drop their state, and return them in time order.
    /// A watermark that does not advance is ignored and fires nothing.
    pub fn advance_watermark(&mut self, wm: i64) -> Vec<Fired> {
        if wm <= self.watermark {
            return Vec::new();
        }
        self.watermark = wm;

        // Which (key, window) cells are complete now?
        let done: Vec<(String, i64)> = self
            .state
            .iter()
            .filter(|((_, ws), _)| ws + self.size <= wm)
            .map(|((k, ws), _)| (k.clone(), *ws))
            .collect();

        let mut fired = Vec::new();
        for (k, ws) in done {
            let acc = self.state.remove(&(k.clone(), ws)).unwrap();
            fired.push(Fired { key: k, window_start: ws, window_end: ws + self.size, acc });
        }
        // state is iterated in (key, window_start) order, so `fired` is
        // already sorted by key then time.
        fired
    }

    pub fn open_windows(&self) -> usize {
        self.state.len()
    }
}
```

The two guards are the whole lesson. In `process`, `ws + self.size <= self.watermark` asks "has this
record's window already closed?" and refuses it if so -- there is no open accumulator to fold it into,
and creating one would be resurrecting a window we already declared final. In `advance_watermark`, the
same comparison picks out the windows to fire. One predicate, used to admit records on one side and to
retire windows on the other; they are the same question asked from the two directions.

Because the state is a `BTreeMap` ordered on `(key, window_start)`, iterating it to find the completed
windows yields them already sorted, so `fired` comes out in key-then-time order without a sort. That is
the ordering we paid for in step 1 being refunded here, exactly as promised.

Now scaffold and drive it. The test feeds a window's worth of records, steps the watermark past the
window end, and checks that the window fires with the right final accumulator and then the state is
empty.

```console runnable
$ mkdir -p ~/lab/winop-wm/src && cd ~/lab/winop-wm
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

#[derive(Clone, Debug, PartialEq)]
pub struct Fired { pub key: String, pub window_start: i64, pub window_end: i64, pub acc: Acc }

pub struct WindowOperator { size: i64, watermark: i64, state: BTreeMap<(String, i64), Acc> }

impl WindowOperator {
    pub fn new(size: i64) -> WindowOperator {
        assert!(size > 0, "window size must be positive");
        WindowOperator { size, watermark: i64::MIN, state: BTreeMap::new() }
    }
    pub fn window_start(&self, t: i64) -> i64 { t - t.rem_euclid(self.size) }
    pub fn watermark(&self) -> i64 { self.watermark }
    pub fn process(&mut self, rec: &Record) -> bool {
        let ws = self.window_start(rec.event_time);
        if ws + self.size <= self.watermark { return false; }
        let acc = self.state.entry((rec.key.clone(), ws)).or_default();
        acc.count += 1;
        acc.sum += rec.value;
        true
    }
    pub fn advance_watermark(&mut self, wm: i64) -> Vec<Fired> {
        if wm <= self.watermark { return Vec::new(); }
        self.watermark = wm;
        let done: Vec<(String, i64)> = self.state.iter()
            .filter(|((_, ws), _)| ws + self.size <= wm)
            .map(|((k, ws), _)| (k.clone(), *ws)).collect();
        let mut fired = Vec::new();
        for (k, ws) in done {
            let acc = self.state.remove(&(k.clone(), ws)).unwrap();
            fired.push(Fired { key: k, window_start: ws, window_end: ws + self.size, acc });
        }
        fired
    }
    pub fn open_windows(&self) -> usize { self.state.len() }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn window_fires_then_state_is_freed() {
        let mut op = WindowOperator::new(10);
        op.process(&Record { key: "a".into(), event_time: 2, value: 5 });
        op.process(&Record { key: "a".into(), event_time: 4, value: 5 });
        op.process(&Record { key: "a".into(), event_time: 12, value: 9 }); // window [10,20)
        assert_eq!(op.open_windows(), 2);
        // watermark reaches the end of [0,10): it fires, [10,20) stays open
        let fired = op.advance_watermark(10);
        assert_eq!(fired, vec![Fired {
            key: "a".into(), window_start: 0, window_end: 10, acc: Acc { count: 2, sum: 10 },
        }]);
        assert_eq!(op.open_windows(), 1); // [0,10) retired, [10,20) remains
        // a record for the already-closed window is dropped
        assert_eq!(op.process(&Record { key: "a".into(), event_time: 3, value: 1 }), false);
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

The window `[0,10)` fires with `count=2, sum=10`, its state is freed, and the next window stays open.
A late record for the closed window -- event time 3, well below the watermark of 10 -- is refused.

## The crude drop, and why it is not the end

That `false` from `process` is a real decision, and right now it is a blunt one: a record for a closed
window is thrown on the floor. For a lot of streams that is exactly wrong. Event time and processing
time diverge -- a phone goes through a tunnel and uploads its events ten minutes late, a batch of logs
is retried after a network blip -- and those records carry event times below the current watermark
through no fault of their own. Dropping them silently means the counts are quietly wrong, and nobody
sees it happen.

The reason the drop is crude is that it treats "the watermark has passed" as "the window is gone
forever," when in practice you often want a grace period: keep a just-closed window's state around for a
little while longer, so a record that is only *slightly* late can still update the result, and the
updated result can be re-emitted. That grace period is **allowed lateness**, and routing records against
it -- updating a window that is late but within the grace, dropping one that is hopelessly late, and
recording which happened -- is the final lesson of this module.

For now, hold the shape clearly: the watermark closes windows, firing frees their state in time order,
and the operator no longer grows without bound. What it does with the records that miss the deadline is
the last thing to get right.

```quiz
id: wm-definition
question: "A watermark has value W. What does the stream processor take that to mean?"
options:
  - text: "Every record with an event time below W has already arrived; no record seen from now on will have an event time less than W"
    correct: true
  - text: "Exactly W records have been processed so far"
    correct: false
  - text: "The processor's wall clock has reached time W"
    correct: false
  - text: "The next record to arrive will have event time W"
    correct: false
explain: "The watermark is a claim about event-time completeness, not about count or wall-clock time: it asserts that the stream has made progress past W, so anything earlier than W is in. It is a statement about what will not arrive, made on an unbounded stream, so the processor can only compute it heuristically -- typically the maximum event time seen minus a slack. When the heuristic is wrong, a record arrives below the watermark, which is late data."
```

```quiz
id: wm-complete
question: "The operator uses tumbling windows of width 10. When does it treat the window [0, 10) as complete and fire it?"
options:
  - text: "When the watermark reaches or passes 10 (window_start + size), because then no record below 10 can still arrive"
    correct: true
  - text: "When it has accumulated 10 records into the window"
    correct: false
  - text: "As soon as a record with event time 10 or more arrives"
    correct: false
  - text: "When the watermark reaches 9, the last event time the window accepts"
    correct: false
explain: "The window covers [0, 10), event times 0 through 9. It is complete exactly when the watermark promises nothing below 10 is still coming, which is watermark >= 10. Firing on a single record with time >= 10 would be wrong, because the stream can be out of order -- another record with time 7 might still be behind it. The watermark, not any individual record, is the signal that event time has truly moved past the window's end."
```

```quiz
id: wm-monotonic
question: "Why does advance_watermark ignore any value that is not greater than the current watermark?"
options:
  - text: "A watermark must be monotonic; letting it move backward would re-open windows already declared complete and fired, which is incoherent"
    correct: true
  - text: "Moving the watermark backward is slow, so it is skipped as an optimization"
    correct: false
  - text: "A smaller watermark would fire too many windows at once and exhaust memory"
    correct: false
  - text: "The watermark can only change by exactly the window size each step"
    correct: false
explain: "Firing a window on watermark >= window_end is a promise that the window is final. If the watermark could then move back below that end, the promise would be revoked for a window whose state has already been emitted and dropped -- there is nothing left to re-open. Monotonicity is what makes 'fired' mean 'done'. Real sources compute the watermark as a running maximum precisely so it never regresses; the operator enforces it defensively as well."
```

```quiz
id: wm-drop
question: "In this step, process returns false for a record whose window has already fired. Why is that the crude version, and what refines it?"
options:
  - text: "It drops a legitimately late record silently, making counts quietly wrong; allowed lateness keeps a just-closed window's state for a grace period so a slightly-late record can still update and re-emit it"
    correct: true
  - text: "It is crude because it is slow; a HashMap lookup would refine it"
    correct: false
  - text: "It is crude because it should fire the window again; re-firing on every late record refines it"
    correct: false
  - text: "Nothing refines it: once the watermark passes, dropping is always the correct behavior"
    correct: false
explain: "Event time and processing time diverge, so records routinely arrive with event times below the watermark through no fault of their own -- a delayed upload, a retried batch. Dropping them silently corrupts the result with no signal. Allowed lateness gives a window a grace period past its firing: its state is retained a while longer, a within-grace record updates it and the window re-emits, and only a record past the grace is finally dropped -- and that drop is recorded rather than silent. That is the last lesson."
```

## Practice

```task
id: xw-watermark-fires
title: "Close a window on the watermark"
goal: |
  The crate at `/home/learner/lab/winop/watermark` carries the step-2 operator. It has the `watermark`
  field, the `window_start`, `watermark` and `open_windows` methods, and the `Fired` type. Two methods
  are stubbed with `todo!()`: `process` and `advance_watermark`.

  Implement both so the operator closes windows on the watermark:

  - `process(rec)` returns `false` and changes nothing if the record's window has already closed, that
    is if `window_start + size <= watermark`. Otherwise it folds the record into the `(key,
    window_start)` accumulator (count += 1, sum += value) and returns `true`.
  - `advance_watermark(wm)` returns an empty `Vec` and changes nothing if `wm <= self.watermark`.
    Otherwise it sets the watermark to `wm`, removes every `(key, window_start)` whose
    `window_start + size <= wm`, and returns those as `Fired { key, window_start, window_end, acc }`
    values. Iterating the `BTreeMap` yields them in key-then-time order, so do not sort.

  When you are done, `cargo test` must pass: one window fires with its final accumulator, its state is
  freed, a later window stays open, and a record for the closed window is dropped.
folder: /home/learner/lab/winop/watermark
setup: |
  mkdir -p /home/learner/lab/winop/watermark/src
  cd /home/learner/lab/winop/watermark
  printf '[package]\nname = "winop"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
  cat > src/lib.rs <<'RS'
  use std::collections::BTreeMap;

  #[derive(Clone, Debug)]
  pub struct Record { pub key: String, pub event_time: i64, pub value: i64 }

  #[derive(Clone, Copy, Debug, Default, PartialEq)]
  pub struct Acc { pub count: i64, pub sum: i64 }

  #[derive(Clone, Debug, PartialEq)]
  pub struct Fired { pub key: String, pub window_start: i64, pub window_end: i64, pub acc: Acc }

  pub struct WindowOperator { size: i64, watermark: i64, state: BTreeMap<(String, i64), Acc> }

  impl WindowOperator {
      pub fn new(size: i64) -> WindowOperator {
          assert!(size > 0, "window size must be positive");
          WindowOperator { size, watermark: i64::MIN, state: BTreeMap::new() }
      }
      pub fn window_start(&self, t: i64) -> i64 { t - t.rem_euclid(self.size) }
      pub fn watermark(&self) -> i64 { self.watermark }

      pub fn process(&mut self, _rec: &Record) -> bool {
          todo!("drop if the window has closed, else fold the record in and return true")
      }

      pub fn advance_watermark(&mut self, _wm: i64) -> Vec<Fired> {
          todo!("ignore a non-advance, else fire and retire every window the watermark has passed")
      }

      pub fn open_windows(&self) -> usize { self.state.len() }
  }
  RS
hints:
  - "process: `let ws = self.window_start(rec.event_time); if ws + self.size <= self.watermark { return false; }` then fold and return true."
  - "advance_watermark: `if wm <= self.watermark { return Vec::new(); }` then `self.watermark = wm;`."
  - "Collect the done keys first (filter on `ws + self.size <= wm`), then remove each and push a Fired; iterating the BTreeMap keeps them ordered."
checks:
  - name: "the watermark fires windows in order, frees state, and drops closed-window records"
    run: |
        sy-test /home/learner/lab/winop/watermark <<'RS'
        use winop::{WindowOperator, Record, Acc, Fired};

        #[test]
        fn fires_and_frees() {
            let mut op = WindowOperator::new(10);
            op.process(&Record { key: "a".into(), event_time: 2, value: 5 });
            op.process(&Record { key: "a".into(), event_time: 4, value: 5 });
            op.process(&Record { key: "a".into(), event_time: 12, value: 9 });
            assert_eq!(op.open_windows(), 2);
            let fired = op.advance_watermark(10);
            assert_eq!(fired, vec![Fired {
                key: "a".into(), window_start: 0, window_end: 10, acc: Acc { count: 2, sum: 10 },
            }]);
            assert_eq!(op.open_windows(), 1);
            assert_eq!(op.process(&Record { key: "a".into(), event_time: 3, value: 1 }), false);
            assert_eq!(op.watermark(), 10);
        }

        #[test]
        fn non_advance_fires_nothing() {
            let mut op = WindowOperator::new(10);
            op.process(&Record { key: "a".into(), event_time: 2, value: 5 });
            assert_eq!(op.advance_watermark(10).len(), 1);
            assert!(op.advance_watermark(5).is_empty());  // backward: ignored
            assert!(op.advance_watermark(10).is_empty()); // equal: ignored
        }

        #[test]
        fn fires_many_in_time_order() {
            let mut op = WindowOperator::new(10);
            op.process(&Record { key: "b".into(), event_time: 25, value: 1 });
            op.process(&Record { key: "a".into(), event_time: 5,  value: 1 });
            op.process(&Record { key: "a".into(), event_time: 15, value: 1 });
            let fired = op.advance_watermark(100);
            let got: Vec<(String, i64)> = fired.iter()
                .map(|f| (f.key.clone(), f.window_start)).collect();
            assert_eq!(got, vec![
                ("a".into(), 0), ("a".into(), 10), ("b".into(), 20),
            ]);
            assert_eq!(op.open_windows(), 0);
        }
        RS
    expect: ok
    timeout: 180
  - name: "the stubs are gone"
    run: |
      cd /home/learner/lab/winop/watermark
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED; else echo DONE; fi
    expect: DONE
solution: |
  cd /home/learner/lab/winop/watermark
  cat > src/lib.rs <<'RS'
  use std::collections::BTreeMap;

  #[derive(Clone, Debug)]
  pub struct Record { pub key: String, pub event_time: i64, pub value: i64 }

  #[derive(Clone, Copy, Debug, Default, PartialEq)]
  pub struct Acc { pub count: i64, pub sum: i64 }

  #[derive(Clone, Debug, PartialEq)]
  pub struct Fired { pub key: String, pub window_start: i64, pub window_end: i64, pub acc: Acc }

  pub struct WindowOperator { size: i64, watermark: i64, state: BTreeMap<(String, i64), Acc> }

  impl WindowOperator {
      pub fn new(size: i64) -> WindowOperator {
          assert!(size > 0, "window size must be positive");
          WindowOperator { size, watermark: i64::MIN, state: BTreeMap::new() }
      }
      pub fn window_start(&self, t: i64) -> i64 { t - t.rem_euclid(self.size) }
      pub fn watermark(&self) -> i64 { self.watermark }

      pub fn process(&mut self, rec: &Record) -> bool {
          let ws = self.window_start(rec.event_time);
          if ws + self.size <= self.watermark { return false; }
          let acc = self.state.entry((rec.key.clone(), ws)).or_default();
          acc.count += 1;
          acc.sum += rec.value;
          true
      }

      pub fn advance_watermark(&mut self, wm: i64) -> Vec<Fired> {
          if wm <= self.watermark { return Vec::new(); }
          self.watermark = wm;
          let done: Vec<(String, i64)> = self.state.iter()
              .filter(|((_, ws), _)| ws + self.size <= wm)
              .map(|((k, ws), _)| (k.clone(), *ws)).collect();
          let mut fired = Vec::new();
          for (k, ws) in done {
              let acc = self.state.remove(&(k.clone(), ws)).unwrap();
              fired.push(Fired { key: k, window_start: ws, window_end: ws + self.size, acc });
          }
          fired
      }

      pub fn open_windows(&self) -> usize { self.state.len() }
  }
  RS
  cargo test -q
```

The operator now has a clock. Windows close the instant the watermark passes their end, fire in time
order, and free their state, so the memory footprint tracks the number of *open* windows rather than
every window ever seen. The one rough edge is the silent drop of a late record. The final lesson turns
that into a deliberate policy -- update within a grace, drop beyond it -- and captures each decision as
evidence you can assert on.
