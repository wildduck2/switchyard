---
id: emitting-and-late-data
title: "Emitting and late data"
summary: "A window firing is only half of emitting a result. The other half is what the operator does with a record that shows up after its window has fired. This lesson adds allowed lateness: a grace period that keeps a just-closed window's state alive a little longer, so a slightly-late record updates the result and the window re-emits, while a hopelessly-late record is dropped on purpose rather than by accident. You finish the operator, drive it through an on-time fire, a late update and a drop, and capture each routing decision as evidence you assert invariants on -- the same capture-then-assert discipline every timing-dependent lab in this course uses."
minutes: 36
objectives:
  - "Emit a window's result when it fires and distinguish an on-time result from a later update to it"
  - "Add allowed lateness as a grace period that retains a fired window's state before garbage-collecting it"
  - "Route each record to one of three outcomes: buffered, a late update that re-emits, or dropped past the grace"
  - "Explain why a dropped late record must be recorded, not discarded silently, and where a side output or DLQ fits"
  - "Capture each routing decision with cap and assert the invariants with assert-evidence rather than racing a live run"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 11: Stream Processing"
    url: https://dataintensive.net/
  - title: "The Dataflow Model (Akidau et al., VLDB 2015)"
    url: https://www.vldb.org/pvldb/vol8/p1792-Akidau.pdf
resources:
  - title: "Streaming Systems (Akidau, Chernyak, Lax)"
    url: https://www.oreilly.com/library/view/streaming-systems/9781491983867/
    kind: book
    note: "Chapter 2 on triggers, allowed lateness and refinements -- updating an already-emitted window."
---

The operator closes a window when the watermark passes its end, emits the final accumulator, and -- in
the last lesson -- immediately drops the window's state and refuses any later record for it. That refusal
is the loose end. In a real stream, records arrive out of order and some arrive genuinely late: a mobile
client was offline, a partition was slow, a batch was retried after a blip. Those records carry event
times below the watermark through no fault of their own, and throwing them away without a trace means
the result is quietly wrong and nobody can tell. This lesson closes the loop with two moves: a grace
period that lets a slightly-late record still count, and a deliberate, recorded drop for records that
miss even that.

## Firing is not the end of a window's life

The watermark is a heuristic, so "the window is complete" is really "the window is complete *as far as
we can tell*." Allowed lateness turns that hedge into a policy. When a window fires, you emit its result
-- but you keep its state alive for a further `allowed_lateness` of event time. During that grace, a
record that belongs to the window is still folded in, and the window **re-emits** an updated result.
Only when the watermark has moved past `window_end + allowed_lateness` is the state finally
garbage-collected; after that, a record for the window has nowhere to go.

So a window has a longer life than "open, then gone." It is open, then it fires (its first, on-time
result), then it lingers through the grace accepting updates, then it is collected.

```mermaid
stateDiagram-v2
  [*] --> Open: first record assigned
  Open --> Fired: watermark &ge; window_end
  Fired --> Fired: late record within grace -> update and re-emit
  Fired --> Collected: watermark &ge; window_end + allowed_lateness
  Collected --> [*]
  note right of Fired
    State is still held here.
    The on-time result is out,
    but it can still be revised.
  end note
  note right of Collected
    State is gone. A record now
    is too late: drop and record it.
  end note
```

This is why a streaming result is not always a single final number -- it can be a value that is emitted
on time and then **refined** as stragglers land, with each refinement superseding the last. Downstream
has to be able to accept an update to a window it was already told about, which is one reason idempotent,
keyed sinks matter so much in the exactly-once module: a re-emitted window result must overwrite, not
double-count.

## Three outcomes for a record

With a grace period, processing a record is a three-way decision driven entirely by where the record's
window sits relative to the watermark.

```mermaid
flowchart TB
  R["record: window [ws, we)"] --> G{"we + lateness<br/>&le; watermark?"}
  G -->|yes| D["Dropped:<br/>grace expired, state gone"]
  G -->|no| F["fold into the accumulator"]
  F --> E{"we &le; watermark?"}
  E -->|yes| U["LateUpdate:<br/>window already fired, re-emit"]
  E -->|no| B["Buffered:<br/>window still open"]
```

Read it top to bottom. First the drop test: if the watermark has already passed `window_end + lateness`,
the window was collected and there is nothing to fold into -- the record is too late, and it is dropped.
Otherwise the record is folded in, and the only remaining question is whether the window had already
fired. If the watermark is past `window_end`, the window fired during the grace, so this fold is a late
update and the window re-emits. If not, the window is still open and the record is just buffered toward
its eventual first firing. One record, three fates, and which one it meets is pure arithmetic on the
watermark.

## Drop on purpose, and say so

The one outcome you must never make silent is the drop. A record that is folded in is accounted for; a
record that is dropped is a gap in the result, and a gap nobody records is a gap nobody can trust the
number around. Production operators send dropped-late records to a **side output** -- a second stream,
often wired to a dead-letter queue -- so the count of what was dropped is itself a monitored metric. If
that number climbs, your watermark slack is too tight, or an upstream source is lagging, and the side
output is how you find out before someone downstream notices their totals do not add up. The
backpressure-and-DLQ module builds the queue; here the discipline is simply that a drop is an event with
a record, not an absence.

That discipline is also how we grade this lesson. Whether a given record is on time, late-within-grace,
or dropped depends on the exact interleaving of records and watermark steps, which is timing-dependent.
So we do not assert on a live run. The operator's driver prints one line per routing decision, we
**capture** each as a JSON record with `cap`, and then we assert **invariants** over the captured
evidence with `assert-evidence` -- exactly the capture-then-assert pattern the partial-failure lab
introduced.

## Build it

The operator gains an `allowed_lateness`, a `fired` set to remember which windows have already emitted,
a `Route` return from `process`, and a two-phase `advance_watermark` that fires newly-complete windows
(keeping their state) and then collects windows whose grace has expired.

```rust
//! A windowed stream operator -- step 3: emitting results and routing late data.

use std::collections::{BTreeMap, BTreeSet};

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

#[derive(Clone, Debug, PartialEq)]
pub struct Fired {
    pub key: String,
    pub window_start: i64,
    pub window_end: i64,
    pub acc: Acc,
}

/// What became of a record. The side output a real operator keeps for
/// dropped records is the Dropped arm.
#[derive(Clone, Debug, PartialEq)]
pub enum Route {
    Buffered,
    LateUpdate(Fired),
    Dropped,
}

pub struct WindowOperator {
    size: i64,
    allowed_lateness: i64,
    watermark: i64,
    state: BTreeMap<(String, i64), Acc>,
    fired: BTreeSet<(String, i64)>,
}

impl WindowOperator {
    pub fn new(size: i64, allowed_lateness: i64) -> WindowOperator {
        assert!(size > 0, "window size must be positive");
        assert!(allowed_lateness >= 0, "allowed lateness cannot be negative");
        WindowOperator {
            size,
            allowed_lateness,
            watermark: i64::MIN,
            state: BTreeMap::new(),
            fired: BTreeSet::new(),
        }
    }

    pub fn window_start(&self, t: i64) -> i64 {
        t - t.rem_euclid(self.size)
    }

    pub fn watermark(&self) -> i64 {
        self.watermark
    }

    /// Fold a record in and say what became of it.
    pub fn process(&mut self, rec: &Record) -> Route {
        let ws = self.window_start(rec.event_time);
        let we = ws + self.size;

        // Past the grace: the window was collected, nowhere to fold.
        if we + self.allowed_lateness <= self.watermark {
            return Route::Dropped;
        }

        let acc = self.state.entry((rec.key.clone(), ws)).or_default();
        acc.count += 1;
        acc.sum += rec.value;
        let acc = *acc;

        // Already fired (we are inside the grace): this is a late update.
        if we <= self.watermark {
            Route::LateUpdate(Fired { key: rec.key.clone(), window_start: ws, window_end: we, acc })
        } else {
            Route::Buffered
        }
    }

    /// Advance the watermark: fire newly-complete windows (keeping their
    /// state for the grace), then collect windows whose grace has expired.
    pub fn advance_watermark(&mut self, wm: i64) -> Vec<Fired> {
        if wm <= self.watermark {
            return Vec::new();
        }
        self.watermark = wm;

        // Fire: complete, not yet fired. Keep the state alive.
        let to_fire: Vec<(String, i64)> = self
            .state
            .keys()
            .filter(|(k, ws)| ws + self.size <= wm && !self.fired.contains(&(k.clone(), *ws)))
            .cloned()
            .collect();
        let mut fired = Vec::new();
        for (k, ws) in to_fire {
            let acc = *self.state.get(&(k.clone(), ws)).unwrap();
            self.fired.insert((k.clone(), ws));
            fired.push(Fired { key: k, window_start: ws, window_end: ws + self.size, acc });
        }

        // Collect: grace expired.
        let to_gc: Vec<(String, i64)> = self
            .state
            .keys()
            .filter(|(_, ws)| ws + self.size + self.allowed_lateness <= wm)
            .cloned()
            .collect();
        for key in to_gc {
            self.state.remove(&key);
            self.fired.remove(&key);
        }
        fired
    }

    pub fn open_windows(&self) -> usize {
        self.state.len()
    }
}
```

The driver below runs a fixed scenario: a window of size 10 with 5 of allowed lateness, fed two records,
fired on time, then a within-grace record that revises it, then a watermark step that collects it, then
a record that arrives too late. It prints one `key=value` line per routing decision, in exactly the
shape `cap` wants.

```rust
use winop::{WindowOperator, Record, Route, Fired};

fn tail(kind: &str, f: &Fired) {
    println!("kind={} win={} count={} sum={}", kind, f.window_start, f.acc.count, f.acc.sum);
}

fn main() {
    let mut op = WindowOperator::new(10, 5);
    op.process(&Record { key: "a".into(), event_time: 2, value: 5 });
    op.process(&Record { key: "a".into(), event_time: 4, value: 5 });
    for f in op.advance_watermark(10) {
        tail("ontime", &f); // [0,10) fires: count 2, sum 10
    }
    if let Route::LateUpdate(f) = op.process(&Record { key: "a".into(), event_time: 6, value: 5 }) {
        tail("late", &f);   // within grace: count 3, sum 15
    }
    op.advance_watermark(16); // grace ends at 15; [0,10) collected
    if let Route::Dropped = op.process(&Record { key: "a".into(), event_time: 8, value: 5 }) {
        println!("kind=dropped win=0 time=8");
    }
}
```

Scaffold the crate with both files and run the driver:

```console runnable
$ mkdir -p ~/lab/winop-late/src && cd ~/lab/winop-late
$ cat > Cargo.toml <<'EOF'
[package]
name = "winop"
version = "0.1.0"
edition = "2021"

[[bin]]
name = "driver"
path = "src/main.rs"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
use std::collections::{BTreeMap, BTreeSet};

#[derive(Clone, Debug)]
pub struct Record { pub key: String, pub event_time: i64, pub value: i64 }

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Acc { pub count: i64, pub sum: i64 }

#[derive(Clone, Debug, PartialEq)]
pub struct Fired { pub key: String, pub window_start: i64, pub window_end: i64, pub acc: Acc }

#[derive(Clone, Debug, PartialEq)]
pub enum Route { Buffered, LateUpdate(Fired), Dropped }

pub struct WindowOperator {
    size: i64,
    allowed_lateness: i64,
    watermark: i64,
    state: BTreeMap<(String, i64), Acc>,
    fired: BTreeSet<(String, i64)>,
}

impl WindowOperator {
    pub fn new(size: i64, allowed_lateness: i64) -> WindowOperator {
        assert!(size > 0 && allowed_lateness >= 0);
        WindowOperator { size, allowed_lateness, watermark: i64::MIN,
            state: BTreeMap::new(), fired: BTreeSet::new() }
    }
    pub fn window_start(&self, t: i64) -> i64 { t - t.rem_euclid(self.size) }
    pub fn watermark(&self) -> i64 { self.watermark }
    pub fn process(&mut self, rec: &Record) -> Route {
        let ws = self.window_start(rec.event_time);
        let we = ws + self.size;
        if we + self.allowed_lateness <= self.watermark { return Route::Dropped; }
        let acc = self.state.entry((rec.key.clone(), ws)).or_default();
        acc.count += 1; acc.sum += rec.value;
        let acc = *acc;
        if we <= self.watermark {
            Route::LateUpdate(Fired { key: rec.key.clone(), window_start: ws, window_end: we, acc })
        } else { Route::Buffered }
    }
    pub fn advance_watermark(&mut self, wm: i64) -> Vec<Fired> {
        if wm <= self.watermark { return Vec::new(); }
        self.watermark = wm;
        let to_fire: Vec<(String, i64)> = self.state.keys()
            .filter(|(k, ws)| ws + self.size <= wm && !self.fired.contains(&(k.clone(), *ws)))
            .cloned().collect();
        let mut fired = Vec::new();
        for (k, ws) in to_fire {
            let acc = *self.state.get(&(k.clone(), ws)).unwrap();
            self.fired.insert((k.clone(), ws));
            fired.push(Fired { key: k, window_start: ws, window_end: ws + self.size, acc });
        }
        let to_gc: Vec<(String, i64)> = self.state.keys()
            .filter(|(_, ws)| ws + self.size + self.allowed_lateness <= wm)
            .cloned().collect();
        for key in to_gc { self.state.remove(&key); self.fired.remove(&key); }
        fired
    }
    pub fn open_windows(&self) -> usize { self.state.len() }
}
EOF
$ cat > src/main.rs <<'EOF'
use winop::{WindowOperator, Record, Route, Fired};

fn tail(kind: &str, f: &Fired) {
    println!("kind={} win={} count={} sum={}", kind, f.window_start, f.acc.count, f.acc.sum);
}

fn main() {
    let mut op = WindowOperator::new(10, 5);
    op.process(&Record { key: "a".into(), event_time: 2, value: 5 });
    op.process(&Record { key: "a".into(), event_time: 4, value: 5 });
    for f in op.advance_watermark(10) { tail("ontime", &f); }
    if let Route::LateUpdate(f) = op.process(&Record { key: "a".into(), event_time: 6, value: 5 }) {
        tail("late", &f);
    }
    op.advance_watermark(16);
    if let Route::Dropped = op.process(&Record { key: "a".into(), event_time: 8, value: 5 }) {
        println!("kind=dropped win=0 time=8");
    }
}
EOF
$ cargo run -q --bin driver
kind=ontime win=0 count=2 sum=10
kind=late win=0 count=3 sum=15
kind=dropped win=0 time=8
```

Three lines come out: the on-time result for `[0,10)` at `count=2, sum=10`, the late update to the same
window at `count=3, sum=15` (the straggler at event time 6 landed inside the grace and revised the
already-emitted result), and the drop of the record at event time 8, which arrived after the watermark
cleared `window_end + lateness = 15`.

## Capture the decisions, assert the invariants

Now turn that transient run into evidence and assert what must be true of it. `cap` appends one JSON
line per event to `/tmp/evidence.jsonl`; `assert-evidence` reads it back and checks a count.

```console runnable
$ : > /tmp/evidence.jsonl
$ cargo run -q --bin driver | while read tail; do cap route $tail; done
$ assert-evidence route --where kind=ontime --count 1 && echo "fired once, on time"
assert-evidence ok: event=route where=kind=ontime matches=1
fired once, on time
$ assert-evidence route --where kind=late --where sum=15 --count 1 && echo "revised once, within the grace"
assert-evidence ok: event=route where=sum=15 matches=1
revised once, within the grace
$ assert-evidence route --where kind=dropped --count 1 && echo "dropped once, past the grace"
assert-evidence ok: event=route where=kind=dropped matches=1
dropped once, past the grace
```

The invariants are stable even though the run that produced them was not: exactly one on-time firing of
the window, exactly one late revision that raised its sum to 15, and exactly one drop. If you widened
the allowed lateness to 10, the drop at event time 8 would become a second late update instead -- and the
assertion `kind=dropped --count 1` would fail, which is the operator's policy change showing up as a
change in the evidence rather than as a silent difference in a number.

```quiz
id: late-grace
question: "What does allowed_lateness change about a window's life after it fires?"
options:
  - text: "The window's state is kept for a further grace period after it fires, so a record arriving within the grace is folded in and the window re-emits an updated result; only after the grace is the state collected"
    correct: true
  - text: "It delays the window's first firing until the grace period has elapsed, so results come out later"
    correct: false
  - text: "It widens the window so it covers more event time"
    correct: false
  - text: "It makes the watermark advance more slowly to avoid late data entirely"
    correct: false
explain: "Allowed lateness does not move the window boundaries or the watermark; it extends how long a fired window's state lives. The window still fires on time when the watermark passes its end, but its accumulator is retained until the watermark passes window_end + allowed_lateness. A record landing in that grace updates the accumulator and the window emits a revised result, so a window's output can be a first value followed by refinements. Past the grace the state is gone and a record for the window is dropped."
```

```quiz
id: late-three-ways
question: "A record's window is [ws, we). Which comparison decides it is dropped as too late, rather than folded in?"
options:
  - text: "we + allowed_lateness <= watermark: the grace has expired and the window's state has been collected, so there is nowhere to fold the record"
    correct: true
  - text: "we <= watermark: the window has fired, so any record for it is too late"
    correct: false
  - text: "ws <= watermark: the window has started before the watermark, so it is late"
    correct: false
  - text: "event_time < watermark: the record is behind the watermark, so it is dropped"
    correct: false
explain: "we <= watermark means the window has fired, but within the grace its state still exists, so the record is a late update, not a drop. The record is dropped only once the watermark has passed we + allowed_lateness, the point at which the state was garbage-collected. An event time merely below the watermark is the normal condition for a late record, most of which are still inside the grace and accepted; lateness alone does not mean dropped."
```

```quiz
id: late-side-output
question: "Why should a dropped late record go to a side output or dead-letter queue rather than simply being discarded?"
options:
  - text: "A silent drop is an untracked gap in the result; routing drops to a side output makes the count of dropped records a monitored metric that signals a too-tight watermark or a lagging source"
    correct: true
  - text: "The side output lets the record be folded back into its window later, correcting the result"
    correct: false
  - text: "Dead-letter queues are faster to write to than discarding, so throughput improves"
    correct: false
  - text: "The operator is required to retain every record it has ever seen for replay"
    correct: false
explain: "Once a record is past the grace, it genuinely cannot update its window -- the state is gone. But discarding it with no record means the result silently under-counts and no one can tell by how much. Sending drops to a side output turns the loss into a number you can alarm on: a rising drop count means your watermark slack is too small for the stream's real disorder, or a source is lagging. The DLQ does not fix the window; it makes the failure observable, which is the whole point of the capture discipline in this course."
```

```quiz
id: late-capture
question: "The lesson runs the driver, caps each routing decision, then asserts with assert-evidence, instead of checking the operator's live output directly. Why keep that discipline here, where the scenario is deterministic?"
options:
  - text: "It is the course's uniform capture-then-assert contract: a transient, timing-ordered sequence of decisions becomes a stable record you assert invariants over, so the same check works when the scenario is not deterministic"
    correct: true
  - text: "assert-evidence can read Rust structs directly, so it is the only way to inspect the operator's output"
    correct: false
  - text: "cap re-runs the driver to average out nondeterminism in the result"
    correct: false
  - text: "The live output cannot be compared without a running broker, which cap provides"
    correct: false
explain: "The driver here is deterministic, but routing in general depends on the interleaving of records and watermark steps, which is exactly the kind of transient, order-sensitive behavior that races a live assertion. Capturing each decision to /tmp/evidence.jsonl and asserting an invariant -- one on-time firing, one revision to sum 15, one drop -- gives a check that is stable and reads the same whether or not the ordering is fixed. Using the same pattern everywhere means a timing-dependent lab and a deterministic one are graded the same way."
```

## Practice

```task
id: xw-route-late-data
title: "Route late data and capture the decisions"
goal: |
  The crate at `/home/learner/lab/winop/late` is the finished operator with allowed lateness. Its
  `advance_watermark` (fire-then-collect), `new`, `window_start` and `watermark` methods are written,
  and `src/main.rs` drives a fixed scenario and prints one `key=value` line per routing decision. One
  method is stubbed with `todo!()`: `process`.

  Implement `process(rec) -> Route` with the three-way rule:

  1. Compute `ws = window_start(event_time)` and `we = ws + size`.
  2. If `we + allowed_lateness <= watermark`, the window's grace has expired: return `Route::Dropped`
     and change nothing.
  3. Otherwise fold the record into the `(key, ws)` accumulator (count += 1, sum += value).
  4. If `we <= watermark` the window had already fired, so this is a late update: return
     `Route::LateUpdate(Fired { key, window_start: ws, window_end: we, acc })` with the updated acc.
     Otherwise return `Route::Buffered`.

  Then run the driver, capture each printed line as the event `route` with `cap`, and the checks assert
  the invariants: exactly one on-time firing, one late revision to sum 15, and one drop.
folder: /home/learner/lab/winop/late
setup: |
  mkdir -p /home/learner/lab/winop/late/src
  cd /home/learner/lab/winop/late
  : > /tmp/evidence.jsonl
  printf '[package]\nname = "winop"\nversion = "0.1.0"\nedition = "2021"\n\n[[bin]]\nname = "driver"\npath = "src/main.rs"\n\n[dependencies]\n' > Cargo.toml
  cat > src/lib.rs <<'RS'
  use std::collections::{BTreeMap, BTreeSet};

  #[derive(Clone, Debug)]
  pub struct Record { pub key: String, pub event_time: i64, pub value: i64 }

  #[derive(Clone, Copy, Debug, Default, PartialEq)]
  pub struct Acc { pub count: i64, pub sum: i64 }

  #[derive(Clone, Debug, PartialEq)]
  pub struct Fired { pub key: String, pub window_start: i64, pub window_end: i64, pub acc: Acc }

  #[derive(Clone, Debug, PartialEq)]
  pub enum Route { Buffered, LateUpdate(Fired), Dropped }

  pub struct WindowOperator {
      size: i64,
      allowed_lateness: i64,
      watermark: i64,
      state: BTreeMap<(String, i64), Acc>,
      fired: BTreeSet<(String, i64)>,
  }

  impl WindowOperator {
      pub fn new(size: i64, allowed_lateness: i64) -> WindowOperator {
          assert!(size > 0 && allowed_lateness >= 0);
          WindowOperator { size, allowed_lateness, watermark: i64::MIN,
              state: BTreeMap::new(), fired: BTreeSet::new() }
      }
      pub fn window_start(&self, t: i64) -> i64 { t - t.rem_euclid(self.size) }
      pub fn watermark(&self) -> i64 { self.watermark }

      pub fn process(&mut self, _rec: &Record) -> Route {
          todo!("three-way route: Dropped past grace, LateUpdate if already fired, else Buffered")
      }

      pub fn advance_watermark(&mut self, wm: i64) -> Vec<Fired> {
          if wm <= self.watermark { return Vec::new(); }
          self.watermark = wm;
          let to_fire: Vec<(String, i64)> = self.state.keys()
              .filter(|(k, ws)| ws + self.size <= wm && !self.fired.contains(&(k.clone(), *ws)))
              .cloned().collect();
          let mut fired = Vec::new();
          for (k, ws) in to_fire {
              let acc = *self.state.get(&(k.clone(), ws)).unwrap();
              self.fired.insert((k.clone(), ws));
              fired.push(Fired { key: k, window_start: ws, window_end: ws + self.size, acc });
          }
          let to_gc: Vec<(String, i64)> = self.state.keys()
              .filter(|(_, ws)| ws + self.size + self.allowed_lateness <= wm)
              .cloned().collect();
          for key in to_gc { self.state.remove(&key); self.fired.remove(&key); }
          fired
      }
      pub fn open_windows(&self) -> usize { self.state.len() }
  }
  RS
  cat > src/main.rs <<'RS'
  use winop::{WindowOperator, Record, Route, Fired};

  fn tail(kind: &str, f: &Fired) {
      println!("kind={} win={} count={} sum={}", kind, f.window_start, f.acc.count, f.acc.sum);
  }

  fn main() {
      let mut op = WindowOperator::new(10, 5);
      op.process(&Record { key: "a".into(), event_time: 2, value: 5 });
      op.process(&Record { key: "a".into(), event_time: 4, value: 5 });
      for f in op.advance_watermark(10) { tail("ontime", &f); }
      if let Route::LateUpdate(f) = op.process(&Record { key: "a".into(), event_time: 6, value: 5 }) {
          tail("late", &f);
      }
      op.advance_watermark(16);
      if let Route::Dropped = op.process(&Record { key: "a".into(), event_time: 8, value: 5 }) {
          println!("kind=dropped win=0 time=8");
      }
  }
  RS
hints:
  - "The drop test comes first and must change nothing: `if we + self.allowed_lateness <= self.watermark { return Route::Dropped; }`."
  - "Fold with `let acc = self.state.entry((rec.key.clone(), ws)).or_default(); acc.count += 1; acc.sum += rec.value; let acc = *acc;` to end the mutable borrow before you read the watermark."
  - "After folding, `if we <= self.watermark` means the window already fired, so return LateUpdate with the updated acc; otherwise Buffered."
checks:
  - name: "the window fired exactly once on time"
    run: assert-evidence route --where kind=ontime --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "a late record within the grace revised the result to sum 15"
    run: assert-evidence route --where kind=late --where sum=15 --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "exactly one record was dropped past the grace"
    run: assert-evidence route --where kind=dropped --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the stub is gone"
    run: |
      cd /home/learner/lab/winop/late
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED; else echo DONE; fi
    expect: DONE
solution: |
  cd /home/learner/lab/winop/late
  cat > src/lib.rs <<'RS'
  use std::collections::{BTreeMap, BTreeSet};

  #[derive(Clone, Debug)]
  pub struct Record { pub key: String, pub event_time: i64, pub value: i64 }

  #[derive(Clone, Copy, Debug, Default, PartialEq)]
  pub struct Acc { pub count: i64, pub sum: i64 }

  #[derive(Clone, Debug, PartialEq)]
  pub struct Fired { pub key: String, pub window_start: i64, pub window_end: i64, pub acc: Acc }

  #[derive(Clone, Debug, PartialEq)]
  pub enum Route { Buffered, LateUpdate(Fired), Dropped }

  pub struct WindowOperator {
      size: i64,
      allowed_lateness: i64,
      watermark: i64,
      state: BTreeMap<(String, i64), Acc>,
      fired: BTreeSet<(String, i64)>,
  }

  impl WindowOperator {
      pub fn new(size: i64, allowed_lateness: i64) -> WindowOperator {
          assert!(size > 0 && allowed_lateness >= 0);
          WindowOperator { size, allowed_lateness, watermark: i64::MIN,
              state: BTreeMap::new(), fired: BTreeSet::new() }
      }
      pub fn window_start(&self, t: i64) -> i64 { t - t.rem_euclid(self.size) }
      pub fn watermark(&self) -> i64 { self.watermark }

      pub fn process(&mut self, rec: &Record) -> Route {
          let ws = self.window_start(rec.event_time);
          let we = ws + self.size;
          if we + self.allowed_lateness <= self.watermark { return Route::Dropped; }
          let acc = self.state.entry((rec.key.clone(), ws)).or_default();
          acc.count += 1; acc.sum += rec.value;
          let acc = *acc;
          if we <= self.watermark {
              Route::LateUpdate(Fired { key: rec.key.clone(), window_start: ws, window_end: we, acc })
          } else { Route::Buffered }
      }

      pub fn advance_watermark(&mut self, wm: i64) -> Vec<Fired> {
          if wm <= self.watermark { return Vec::new(); }
          self.watermark = wm;
          let to_fire: Vec<(String, i64)> = self.state.keys()
              .filter(|(k, ws)| ws + self.size <= wm && !self.fired.contains(&(k.clone(), *ws)))
              .cloned().collect();
          let mut fired = Vec::new();
          for (k, ws) in to_fire {
              let acc = *self.state.get(&(k.clone(), ws)).unwrap();
              self.fired.insert((k.clone(), ws));
              fired.push(Fired { key: k, window_start: ws, window_end: ws + self.size, acc });
          }
          let to_gc: Vec<(String, i64)> = self.state.keys()
              .filter(|(_, ws)| ws + self.size + self.allowed_lateness <= wm)
              .cloned().collect();
          for key in to_gc { self.state.remove(&key); self.fired.remove(&key); }
          fired
      }
      pub fn open_windows(&self) -> usize { self.state.len() }
  }
  RS
  : > /tmp/evidence.jsonl
  cargo run -q --bin driver | while read tail; do cap route $tail; done
```

You have built a windowed stream operator from nothing: per-window state in step one, a watermark that
closes windows in step two, and in this step the emission of results and a policy for records that miss
the deadline -- updated within a grace, dropped and recorded beyond it. That is the core of what Flink,
Dataflow and Kafka Streams do, minus the distribution and the persistence. The exactly-once module adds
the piece that makes the operator survive a crash: checkpoint the very state you have been holding here,
so that on recovery the windows, the watermark and the fired set come back exactly as they were, and no
result is lost or doubled.
