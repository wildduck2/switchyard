---
id: deterministic-simulation-testing
title: "Deterministic simulation testing"
summary: "Fault injection against a real system finds bugs but cannot reliably reproduce them, because the schedule that triggered the bug came from real threads and real time. Deterministic simulation testing removes both. You run the whole system single-threaded inside a simulated world, and you feed every nondeterministic choice -- message order, delays, node pauses, disk failures, clock readings -- from a single seeded pseudo-random generator. The run becomes a pure function of its seed: the same seed replays the identical history on any machine, so a seed that finds a bug finds it again, forever, and you can step straight to the line that broke. This is how FoundationDB and TigerBeetle test, and this lesson builds a tiny version in Rust and names the discipline it demands."
minutes: 32
objectives:
  - "State the core claim of deterministic simulation testing: the run is a pure function of the seed, so a failing seed reproduces exactly"
  - "List the sources of ambient nondeterminism that must be removed -- threads, wall-clock time, real I/O, unseeded randomness, address-dependent iteration"
  - "Explain the FoundationDB approach: a single-threaded simulation, injected I/O, swarm testing and buggify"
  - "Explain the TigerBeetle approach: the VOPR, a simulated cluster and storage, and replaying a seed to the exact fault"
  - "Build a seeded simulation in Rust and prove the same seed yields the same trace while different seeds explore different histories"
  - "Remove a source of nondeterminism from a simulation so that a seed reproduces, and say why that single change restores reproducibility"
sources:
  - title: "FoundationDB: testing"
    url: https://apple.github.io/foundationdb/testing.html
  - title: "TigerBeetle documentation"
    url: https://docs.tigerbeetle.com/
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Trouble with Distributed Systems"
    url: https://dataintensive.net/
resources:
  - title: "Will Wilson -- Testing Distributed Systems w/ Deterministic Simulation (FoundationDB talk)"
    url: https://www.youtube.com/watch?v=4fFDFbi3toc
    kind: video
  - title: "TigerBeetle: a programmer-friendly explanation of the simulator (blog)"
    url: https://tigerbeetle.com/blog/
    kind: article
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

The last lesson ended with a complaint: a fault-injection run finds a real bug, but the schedule that
caused it is gone the moment the run ends, because the schedule came from real thread scheduling and
real wall-clock timers. You can rerun the test ten thousand times and never see that exact interleaving
again. The bug is real; the reproduction is a lottery; and a test you cannot reproduce is a test you
cannot debug or prove fixed.

**Deterministic simulation testing** (DST) is the answer, and it is one of the most important ideas in
building reliable distributed systems. The claim is audacious and simple: make the entire run a **pure
function of a single seed**. Give the test the same seed and it produces the identical history --
every message delivered in the same order, every node paused at the same step, every disk returning
the same error, every random choice the same -- on your laptop, in CI, and on a maintainer's machine
three years from now. A seed that finds a bug finds it every single time you run it, and you can replay
it step by step to the exact instruction that broke.

If that is true, testing changes character completely. You stop hoping to stumble into the bad schedule
and start *searching the space of schedules* at millions of simulated events per second, because the
simulation runs far faster than real time -- there are no real network round-trips to wait for and no
real `sleep`s, just a logical clock you advance by fiat. FoundationDB ran the equivalent of centuries
of cluster-time this way before it ever shipped, which is why it had a reputation for not losing data
in an industry where that was not the default.

## What you must give up to get it

Determinism is not free. It is bought by ruthlessly removing every source of nondeterminism from the
program, and there are more than you think. A run can only be a function of its seed if nothing else
can influence it, so the simulation must own all of these:

- **Threads and real concurrency.** Two threads race, and the OS scheduler decides the winner by rules
  you do not control. DST runs the whole system **single-threaded**, with a cooperative scheduler the
  simulation drives. Concurrency is modelled, not performed: the simulator interleaves logical tasks in
  a seeded order, which is both reproducible and far more thorough than whatever your hardware happened
  to do.
- **Wall-clock time.** `clock_gettime`, `Instant::now`, timeouts measured against the real clock -- all
  of it is nondeterministic. The simulation runs on a **logical clock** it advances itself, so a
  "five-second timeout" fires after five simulated seconds regardless of how long the real run took.
- **Real I/O.** The network and the disk are where faults live, so the simulation replaces them with
  models it controls. Messages go into a simulated network that delays, reorders, duplicates and drops
  them on a seeded schedule; writes go to a simulated disk that can be slow, can tear a write, or can
  fail -- again, seeded.
- **Unseeded randomness.** Every `rand()` the program calls must come from *the* seeded generator, not
  from the OS entropy pool or a second RNG. One seed, one generator, threaded through everything.
- **Ambient, address-dependent behaviour.** The sneaky one. Iterating a hash map in Rust or Go visits
  entries in an order that depends on a per-process random seed and on pointer addresses, so the same
  logical state produces different orders on different runs. Anything that leaks the machine's state
  into a decision -- map iteration order, pointer identity, uninitialised memory -- breaks determinism
  silently. You replace it with an order the seed controls.

That list is the price, and it is steep: you often have to write the system in a style that makes the
I/O and the clock injectable from the start. FoundationDB went furthest -- they wrote their own
programming language, Flow, an actor dialect of C++ whose scheduler the simulator could drive, so that
the *exact same code* runs single-threaded under simulation and multi-threaded in production. You get
determinism as a property of the whole codebase, not a test harness bolted on the side.

```mermaid
flowchart TB
  SEED[One seed] --> RNG[Seeded PRNG]
  RNG --> NET[Simulated network<br/>delay / reorder / drop]
  RNG --> DISK[Simulated disk<br/>slow / tear / fail]
  RNG --> CLOCK[Logical clock<br/>advanced by the sim]
  RNG --> SCHED[Cooperative scheduler<br/>interleaves tasks]
  NET --> SUT[System under test<br/>single-threaded]
  DISK --> SUT
  CLOCK --> SUT
  SCHED --> SUT
  SUT --> TRACE[(Deterministic trace)]
  TRACE --> CHK{Invariant held?}
  CHK -->|no| REPLAY[Print the seed -> replay the exact history]
```

## FoundationDB and TigerBeetle, concretely

Two systems made this idea famous and are worth knowing as reference points.

**FoundationDB** runs its entire database -- every node, the network between them, and the disks under
them -- inside one process, single-threaded, driven by the Flow scheduler. The simulator spins up a
cluster of simulated machines, connects them with a simulated network that injects partitions and
latency, and backs them with simulated disks that inject corruption and failure. Two ideas from their
toolkit became standard vocabulary. **Swarm testing** varies *which* faults are even enabled from seed
to seed -- one run allows disk failures but not partitions, another the reverse -- because a fault that
is always on can mask bugs that only appear when it is off. And **buggify** is a macro they sprinkle
through the real code at points where something unlikely-but-legal could happen (a wait could be
longer, a buffer could be smaller, an optional delay could trigger); under simulation each buggify site
flips on with some seeded probability, so the simulator explores the nasty-but-valid behaviours a
normal run would almost never hit. The payoff is that FoundationDB's recovery code -- the hardest,
least-exercised code in any database -- was tested against millions of seeded disaster scenarios before
a customer ever saw it.

**TigerBeetle**, a financial database built a decade later with the same philosophy, made the simulator
the centrepiece and gave it a name: the **VOPR** (the Viewstamped Operation Replicator, a nod to its
consensus protocol, and a pun on the WOPR from *WarGames*). The VOPR simulates a whole cluster, its
network and its storage, deterministically from a seed; it runs continuously, and when a seed trips an
assertion it prints that seed. A maintainer feeds the seed back in and gets the identical failing run,
every time, down to the operation -- so a bug found by a fuzzing fleet overnight is a one-command
reproduction in the morning. TigerBeetle treats a non-reproducible failure as a bug in the simulator
itself, because the entire value proposition rests on the seed being a complete description of the run.

The through-line: a bug is just a seed. Finding bugs is searching seeds, which a fleet of machines can
do around the clock. Reproducing a bug is replaying a seed, which is instant and exact. Proving a fix
is checking that the formerly-failing seed now passes. That is a qualitatively better place to be than
"it failed in CI last Tuesday and we have not seen it since."

## A simulation that is a function of its seed

Here is the whole idea at its smallest. A seeded generator, and a model whose every decision draws from
it. There are no threads, no clock, no sockets -- just a seed and the trace it produces. Build it and
run it.

```sh runnable
mkdir -p ~/lab/dst/sim/src && cd ~/lab/dst/sim
cat > Cargo.toml <<'EOF'
[package]
name = "dst"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
cat > src/lib.rs <<'EOF'
//! A minimal deterministic simulation. The entire run is a pure function of
//! the seed: no threads, no wall-clock time, no real I/O, one generator.

/// A seeded xorshift64* generator. Small, fast, and -- the only property that
/// matters here -- completely determined by its seed.
pub struct Rng(u64);

impl Rng {
    pub fn new(seed: u64) -> Rng {
        // Mix the seed so that seed 0 is not a fixed point of the shifts.
        Rng(seed ^ 0x9E37_79B9_7F4A_7C15)
    }
    pub fn next_u64(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x >> 12;
        x ^= x << 25;
        x ^= x >> 27;
        self.0 = x;
        x.wrapping_mul(0x2545_F491_4F6C_DD1D)
    }
    /// A number in 0..n.
    pub fn below(&mut self, n: u64) -> u64 { self.next_u64() % n }
    /// True with probability pct out of 100.
    pub fn chance(&mut self, pct: u64) -> bool { self.below(100) < pct }
}

/// Simulate a tiny replicated log. Eight writes, values 1..=8, are delivered
/// in a seeded order by a simulated network whose nemesis drops some
/// deliveries. The returned trace is the order values were actually applied,
/// and it is a pure function of the seed.
pub fn run(seed: u64) -> Vec<u64> {
    let mut rng = Rng::new(seed);
    let mut pending: Vec<u64> = (1..=8).collect();
    let mut applied: Vec<u64> = Vec::new();
    while !pending.is_empty() {
        // The network picks which pending message to deliver next.
        let i = rng.below(pending.len() as u64) as usize;
        let msg = pending.remove(i);
        // The nemesis drops one delivery in five.
        if rng.chance(20) { continue; }
        applied.push(msg);
    }
    applied
}
EOF
cat > src/main.rs <<'EOF'
use dst::run;
fn main() {
    for seed in [1u64, 1, 2] {
        println!("seed {:>2} -> {:?}", seed, run(seed));
    }
}
EOF
cargo run -q
```

The output you will see when this is captured shows the same seed producing the same trace twice and a
different seed producing a different one -- which is the entire claim, made concrete:

```console runnable
$ cd ~/lab/dst/sim && cargo run -q
seed  1 -> [8, 4, 3, 6, 2]
seed  1 -> [8, 4, 3, 6, 2]
seed  2 -> [4, 7, 8, 3, 5, 6]
```

Scale that up -- a real network model, real nodes, a real consensus protocol instead of a toy log, an
invariant checked after every step -- and the loop around it writes itself: iterate seeds, run the
simulation, and the first seed whose invariant fails is both the bug report and the reproduction.

```sh runnable
cd ~/lab/dst/sim
cat >> src/lib.rs <<'EOF'

/// Search seeds for one whose trace violates an invariant, returning the
/// first offending seed. Because run(seed) is pure, the caller can replay
/// that exact seed and get the identical failing trace.
pub fn search(seeds: u64, bad: impl Fn(&[u64]) -> bool) -> Option<u64> {
    (0..seeds).find(|&s| bad(&run(s)))
}
EOF
cargo build -q && echo built
```

The search is embarrassingly parallel across seeds and runs at simulation speed, not wall-clock speed,
which is why a cluster of machines running the VOPR overnight explores more disaster scenarios than a
fleet in production would hit in years.

## The task: find the nondeterminism and remove it

The hardest part of DST in practice is not writing the simulator -- it is keeping the system honest, so
that the seed really is a complete description of the run. A single leak of ambient state, and the same
seed produces different runs, and the whole edifice falls: a failing seed no longer reproduces, so a
checker's counterexample is worthless. The practice task hands you a simulation that looks right and
is not: somewhere it lets the real world in. Your job is to find the leak and route that decision
through the seed, the way every DST codebase must.

```task
id: dst-make-it-reproduce
title: "Make the simulation a function of its seed"
goal: |
  The crate at `/home/learner/lab/dst/repro` is a seeded simulation like the one in the lesson, but it
  has a bug: `run(seed)` is **not** a pure function of the seed. Somewhere in `src/lib.rs` a decision
  is drawn from the real wall-clock instead of from the seeded generator, so running the same seed
  twice can produce different traces -- and a failing seed would not reproduce.

  Find the leak and fix it so that every decision in `run` comes from the `Rng`. The behaviour may
  change (that is fine); what must hold is that `run(seed)` returns the identical trace every time it
  is called with the same seed, and that two different seeds generally explore different traces.

  When you are done, `cargo test` must pass, and no wall-clock or system-time call may remain in the
  simulation.
folder: /home/learner/lab/dst/repro
setup: |
  if [ ! -e /home/learner/lab/dst/repro/Cargo.toml ]; then
    mkdir -p /home/learner/lab/dst/repro/src
    cd /home/learner/lab/dst/repro
    printf '[package]\nname = "dst"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  use std::time::SystemTime;

  pub struct Rng(u64);

  impl Rng {
      pub fn new(seed: u64) -> Rng { Rng(seed ^ 0x9E37_79B9_7F4A_7C15) }
      pub fn next_u64(&mut self) -> u64 {
          let mut x = self.0;
          x ^= x >> 12;
          x ^= x << 25;
          x ^= x >> 27;
          self.0 = x;
          x.wrapping_mul(0x2545_F491_4F6C_DD1D)
      }
      pub fn below(&mut self, n: u64) -> u64 { self.next_u64() % n }
      pub fn chance(&mut self, pct: u64) -> bool { self.below(100) < pct }
  }

  pub fn run(seed: u64) -> Vec<u64> {
      let mut rng = Rng::new(seed);
      let mut pending: Vec<u64> = (1..=8).collect();
      let mut applied: Vec<u64> = Vec::new();
      while !pending.is_empty() {
          let i = rng.below(pending.len() as u64) as usize;
          let msg = pending.remove(i);
          // BUG: the nemesis's drop decision is taken from the real clock,
          // not from the seeded generator, so the run is not reproducible.
          let nanos = SystemTime::now()
              .duration_since(SystemTime::UNIX_EPOCH)
              .unwrap()
              .subsec_nanos() as u64;
          if nanos % 5 == 0 { continue; }
          applied.push(msg);
      }
      applied
  }
  RS
  fi
hints:
  - "The leak is the `SystemTime::now()` call deciding the drop. Replace it with a draw from `rng`."
  - "`rng.chance(20)` is a seeded true-with-probability-20% decision -- exactly what the drop should be."
  - "Delete the `use std::time::SystemTime;` line once nothing uses it, or the compiler will warn."
  - "The fix is a few lines: remove the nanos block and write `if rng.chance(20) { continue; }`."
checks:
  - name: "the same seed reproduces, and different seeds explore -- run under a seeded simulation"
    run: |
      sy-test /home/learner/lab/dst/repro <<'RS'
      use dst::run;

      #[test]
      fn same_seed_is_reproducible() {
          for seed in 0u64..50 {
              assert_eq!(run(seed), run(seed), "seed {seed} did not reproduce");
          }
      }

      #[test]
      fn different_seeds_explore() {
          // Not every pair must differ, but across a range the traces must not
          // all be identical, or the simulation is not using the seed at all.
          let base = run(1);
          let any_different = (2u64..40).any(|s| run(s) != base);
          assert!(any_different, "every seed produced the same trace");
      }
      RS
    expect: ok
    timeout: 180
  - name: "no wall-clock call remains in the simulation"
    run: |
      cd /home/learner/lab/dst/repro
      if grep -qE 'SystemTime|Instant::now|::now\(' src/lib.rs; then echo LEAKS; else echo CLEAN; fi
    expect: CLEAN
solution: |
  cd /home/learner/lab/dst/repro
  cat > src/lib.rs <<'RS'
  pub struct Rng(u64);

  impl Rng {
      pub fn new(seed: u64) -> Rng { Rng(seed ^ 0x9E37_79B9_7F4A_7C15) }
      pub fn next_u64(&mut self) -> u64 {
          let mut x = self.0;
          x ^= x >> 12;
          x ^= x << 25;
          x ^= x >> 27;
          self.0 = x;
          x.wrapping_mul(0x2545_F491_4F6C_DD1D)
      }
      pub fn below(&mut self, n: u64) -> u64 { self.next_u64() % n }
      pub fn chance(&mut self, pct: u64) -> bool { self.below(100) < pct }
  }

  pub fn run(seed: u64) -> Vec<u64> {
      let mut rng = Rng::new(seed);
      let mut pending: Vec<u64> = (1..=8).collect();
      let mut applied: Vec<u64> = Vec::new();
      while !pending.is_empty() {
          let i = rng.below(pending.len() as u64) as usize;
          let msg = pending.remove(i);
          if rng.chance(20) { continue; }
          applied.push(msg);
      }
      applied
  }
  RS
  cargo test -q
```

## Where this leaves us

Deterministic simulation testing is the fault-injection loop of the last lesson with its one weakness
removed. The nemesis still injects partitions, pauses and clock skew, and the checker still asserts a
property over a recorded history. The difference is that the world is simulated and seeded, so the run
is reproducible, the search is fast, and a bug is a seed you can hand to anyone.

The catch, worth stating plainly, is that you can only simulate code written to be simulated: the
clock, the network and the disk must be injectable, and no ambient nondeterminism may leak in. That is
a real architectural commitment, which is why the systems that do it best built it in from the first
commit. The next lesson makes the commitment concrete on code you already have -- the Raft state
machine from the consensus part is a pure function of its inputs by construction, so it was *born*
simulable, and we will drive it with a seeded network, find a seed that breaks a safety property, and
replay that seed to the exact step where it broke.

```quiz
id: dst-pure-function
question: "What does it mean to say a deterministic simulation run is 'a pure function of its seed', and why does it matter?"
options:
  - text: "Given the same seed, the run produces the identical history -- every delivery, pause, clock value and random choice the same -- on any machine, so a seed that finds a bug reproduces it exactly and a fix can be proven against that seed"
    correct: true
  - text: "The seed is random, so each run explores a new history and nothing is repeatable"
    correct: false
  - text: "The simulation uses no randomness at all, so every seed gives the same single history"
    correct: false
  - text: "The seed controls only the random number generator, while timing still comes from the real clock"
    correct: false
explain: "Pure means the output depends only on the input: feed the same seed and you get the same run, bit for bit, regardless of machine, load or time of day. That is the whole value. Bugs become seeds -- found by searching seeds, reproduced by replaying a seed, fixed by re-running the formerly-failing seed. It only holds if every nondeterministic choice, including timing and I/O and task interleaving, is drawn from that one seed; any other source of nondeterminism breaks the guarantee."
```

```quiz
id: dst-remove-nondeterminism
question: "Which of these must be removed or controlled for a run to be a function of its seed?"
options:
  - text: "Real threads (run single-threaded with a seeded scheduler), wall-clock time (use a logical clock), real network and disk I/O (simulate them), unseeded randomness (one seeded generator), and address-dependent behaviour like hash-map iteration order"
    correct: true
  - text: "Only the random number generator; threads and clocks do not affect determinism"
    correct: false
  - text: "Only the network; the clock and threads can stay real as long as the network is simulated"
    correct: false
  - text: "Nothing special -- any program is already deterministic if you pass it a seed"
    correct: false
explain: "Determinism is bought by closing every door the real world could come through. Threads must go, because the OS scheduler is nondeterministic -- DST runs single-threaded and interleaves tasks on a seeded schedule. Wall-clock time must become a logical clock the simulation advances. Real I/O must become simulated network and disk the seed controls. All randomness must come from the one seeded generator. And ambient, address-dependent behaviour -- notably hash-map iteration order, which depends on a per-process seed -- must be replaced by an order the seed controls, because it leaks machine state into a decision."
```

```quiz
id: dst-fdb-tb
question: "What do FoundationDB's 'buggify' and 'swarm testing', and TigerBeetle's 'VOPR', have in common as DST techniques?"
options:
  - text: "They all widen or vary the space of behaviours the seeded simulation explores -- buggify flips unlikely-but-legal behaviours on, swarm testing varies which faults are enabled per seed, and the VOPR runs the whole seeded cluster continuously -- while keeping each run reproducible from its seed"
    correct: true
  - text: "They are all ways to make the simulation run faster by skipping faults"
    correct: false
  - text: "They all replace the seeded generator with real randomness to find more bugs"
    correct: false
  - text: "They are unrelated; only the VOPR is a simulation technique"
    correct: false
explain: "All three serve the same goal: explore more of the space of valid-but-nasty behaviours without giving up reproducibility. Buggify sprinkles the real code with points where something unlikely but legal can happen, and the simulator turns each on with a seeded probability. Swarm testing varies which faults are even enabled from seed to seed, so an always-on fault cannot mask bugs that need it off. The VOPR is TigerBeetle's always-running seeded simulator of a whole cluster and its storage. Every one of them still produces a run that a single seed fully describes, so any failure replays exactly."
```

```quiz
id: dst-leak
question: "A simulation uses a seeded RNG for message order but also calls `SystemTime::now()` to decide whether to drop a message. What breaks, and why?"
options:
  - text: "Reproducibility breaks: the drop decisions depend on real time, so running the same seed twice can produce different traces, and a failing seed may not reproduce -- making any counterexample worthless"
    correct: true
  - text: "Nothing breaks, because the message order is still seeded"
    correct: false
  - text: "Performance breaks, but reproducibility is fine"
    correct: false
  - text: "The RNG breaks and starts returning the same number every call"
    correct: false
explain: "The run is only a function of the seed if every decision comes from the seed. The moment one decision -- here, the drop -- is drawn from the real clock, the run depends on when it happened, not just on the seed. Run the same seed twice and the clock has moved, so the traces can differ. That destroys the one guarantee DST exists to provide: a failing seed no longer replays the failing run, so you cannot reproduce, debug or prove a fix. The fix is to route the drop through the same seeded generator, as the task does."
```

```mistakes
- mistake: "Thinking DST means 'no randomness' because it is deterministic"
  fix: "It means all the randomness comes from one seed. The simulation is as random as you like -- that is how it explores schedules -- but the randomness is reproducible, because the seed fully determines the sequence. Determinism is about repeatability, not about the absence of chance."
- mistake: "Leaving the real clock, real threads or real sockets in the code and expecting a seed to reproduce the run"
  fix: "Any one of them leaks nondeterminism and breaks reproducibility. DST requires the clock to be logical, the concurrency to be a seeded cooperative schedule, and the network and disk to be simulated models the seed controls. Code not written this way usually cannot be made deterministic without restructuring its I/O, which is why the best DST systems designed for it from the start."
- mistake: "Forgetting that hash-map iteration order is a source of nondeterminism"
  fix: "In Rust and Go a hash map's iteration order depends on a per-process random seed and on addresses, so the same logical state iterates differently across runs. If any decision depends on that order, the seed no longer determines the run. Sort before iterating, use an ordered structure, or drive the order from the seed."
- mistake: "Searching seeds but never recording which seed failed"
  fix: "The entire payoff is that a bug is a seed. When a run trips an invariant, print the seed. Without it you are back to an unreproducible failure, having paid the full cost of determinism for none of the benefit. Treat a failure whose seed you did not capture, or that does not reproduce from its seed, as a bug in the harness."
- mistake: "Assuming a slow real-time test and a fast simulation explore the same space"
  fix: "A real-time test waits for real round-trips and real timeouts, so it runs a handful of schedules an hour, all close to what your hardware happens to do. A seeded simulation advances a logical clock by fiat and runs millions of varied schedules an hour, including ones real hardware would almost never produce. The simulation explores vastly more, which is the point of removing real time."
```

The simulated world is the tool. The next lesson points it at a real protocol and lets a seed find the
bug.
