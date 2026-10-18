---
id: atomics-and-memory-ordering
title: "Atomics and memory ordering"
summary: "An atomic type, such as `AtomicUsize`, is a number that several threads can change through `&`, one indivisible operation at a time, with no lock. This lesson counts with `fetch_add` from eight threads, then loses updates with a load followed by a store, and fixes it. It lets exactly one thread win with `compare_exchange`, and tries the rest of the `fetch_` family. Then it turns to the `Ordering` every atomic operation takes: `Relaxed` for a counter or a stop flag, and `Release` with `Acquire` when one thread's flag must carry its other writes with it. A litmus test run millions of times on the sandbox's CPU shows the difference."
minutes: 45
objectives:
  - "Share an atomic integer between threads, and change it with `fetch_add` and the other `fetch_` methods"
  - "Explain why a `load` then a `store` loses updates, and replace it with one read-modify-write operation"
  - "Let exactly one thread win with `compare_exchange`, and update with a condition with `try_update`"
  - "Choose `Relaxed` for a counter or a flag that guards nothing else"
  - "Pair a `Release` store with an `Acquire` load to make one thread's earlier writes visible to another"
  - "Explain what `SeqCst` adds, and why x86 hides ordering bugs that ARM shows"
sources:
  - title: "The Rust standard library, Module std::sync::atomic"
    url: https://doc.rust-lang.org/std/sync/atomic/index.html
  - title: "The Rust standard library, Enum std::sync::atomic::Ordering"
    url: https://doc.rust-lang.org/std/sync/atomic/enum.Ordering.html
  - title: "The Rustonomicon, Atomics"
    url: https://doc.rust-lang.org/nomicon/atomics.html
resources:
  - title: "Rust Atomics and Locks, by Mara Bos"
    url: https://marabos.nl/atomics/
    kind: book
    note: "A free online book on atomics, memory ordering and building locks and channels in Rust, by a member of the Rust library team."
  - title: "The Rust standard library, Function std::sync::atomic::fence"
    url: https://doc.rust-lang.org/std/sync/atomic/fn.fence.html
    kind: reference
    note: "A memory fence: ordering without an atomic variable of its own, paired with atomic operations on either side."
  - title: "cppreference, std::memory_order"
    url: https://en.cppreference.com/w/cpp/atomic/memory_order
    kind: reference
    note: "The C++20 memory model that Rust's orderings follow, with the formal definitions of happens-before and synchronizes-with."
---

## An atomic counter

"Atomic types provide primitive shared-memory communication between threads, and are the building blocks of other concurrent types." An `AtomicUsize` is a `usize` that threads change through a shared reference, without a lock. "Atomic variables are safe to share between threads (they implement Sync)", and an atomic can live in a `static`:

```console runnable
$ cat src/main.rs
use std::sync::atomic::{AtomicUsize, Ordering};
use std::thread;

static HITS: AtomicUsize = AtomicUsize::new(0);

fn main() {
    thread::scope(|s| {
        for _ in 0..8 {
            s.spawn(|| {
                for _ in 0..100_000 {
                    HITS.fetch_add(1, Ordering::Relaxed);
                }
            });
        }
    });
    println!("hits: {}", HITS.load(Ordering::Relaxed));
}
$ cargo run -q
hits: 800000
$ uname -m
aarch64
```

- `uname -m` printed `aarch64`: the sandbox runs on a 64-bit ARM CPU. That matters at the end of the lesson.
- `HITS` is a `static`, so the scoped threads reach it without `Arc` or borrowing. `AtomicUsize::new` is a `const fn`, which is what lets it initialise a `static`.
- `fetch_add(1, Ordering::Relaxed)` read the value, added 1 and wrote it back as one indivisible step, and returned the old value. Eight threads did it a hundred thousand times each: `hits: 800000`.
- That's the same total as the `Arc<Mutex<u64>>` in the shared-state lesson, with no lock: no thread ever waited for another to release anything.
- Every atomic operation takes an `Ordering`. "Relaxed operations are appropriate for things that you definitely want to happen, but don’t particularly otherwise care about. For instance, incrementing a counter can be safely done by multiple threads using a relaxed fetch_add if you’re not using the counter to synchronize any other accesses."

## A lost update

Each atomic operation is indivisible. Two of them in a row aren't. The `sed` replaces the `fetch_add` with a `load`, then a `store` of the value plus 1:

```console runnable
$ sed -i 's|HITS.fetch_add(1, Ordering::Relaxed);|let now = HITS.load(Ordering::Relaxed);\n                    HITS.store(now + 1, Ordering::Relaxed);|' src/main.rs && sed -n '9,14p' src/main.rs
            s.spawn(|| {
                for _ in 0..100_000 {
                    let now = HITS.load(Ordering::Relaxed);
                    HITS.store(now + 1, Ordering::Relaxed);
                }
            });
$ for n in 1 2 3; do cargo run -q; done
hits: 248762
hits: 205833
hits: 191522
```

- Three runs, three totals, all below 800000. Each `load` and each `store` is atomic, but between them another thread can store too, and this `store` writes over it.
- Thread A loads 41, thread B loads 41, A stores 42, B stores 42: two adds, one counted. Nothing is undefined here, and nothing crashes. The answer is just wrong.
- `fetch_add` is a read-modify-write operation: one step, so no store can land in the middle. The fix is to say the whole change in one operation.

## compare_exchange

When the change isn't an add, `compare_exchange(current, new, success, failure)` stores `new` only if the value is still `current`, as one step. "The return value is a result indicating whether the new value was written and containing the previous value." Eight threads race to claim a flag:

```console runnable
$ cat src/main.rs
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::thread;

static CLAIMED: AtomicBool = AtomicBool::new(false);
static WINNER: AtomicU32 = AtomicU32::new(0);

fn main() {
    thread::scope(|s| {
        for id in 1..=8 {
            s.spawn(move || {
                // only the first thread to see false gets to set true
                if CLAIMED
                    .compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire)
                    .is_ok()
                {
                    WINNER.store(id, Ordering::Relaxed);
                }
            });
        }
    });
    println!("claimed: {}", CLAIMED.load(Ordering::Relaxed));
    println!("winners: 1, thread {} this time", WINNER.load(Ordering::Relaxed));
    println!("again: {:?}", CLAIMED.compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire));
}
$ cargo run -q
claimed: true
winners: 1, thread 1 this time
again: Err(true)
$ for n in 1 2 3; do cargo run -q | grep thread; done
winners: 1, thread 2 this time
winners: 1, thread 2 this time
winners: 1, thread 1 this time
```

- Each thread tried to swap `false` for `true`. One saw `false` and got `Ok(false)`; the other seven saw `true` and got `Err(true)`, and stored nothing.
- The winner stored its id in `WINNER`. Which thread won changed from run to run, but there was always exactly one.
- `again` tried once more after the threads were done: `Err(true)`, the value it found.
- It takes two orderings: one for when it stores, `AcqRel`, and one for when it only loads, `Acquire`. The next sections are about what those mean.

`compare_exchange_weak` is the same, except that it may fail even when the value matched. That's cheaper on some CPUs, and fine inside a loop that tries again.

## The fetch_ family

The other read-modify-write operations each return the value from before the change:

```console runnable
$ cat src/main.rs
use std::sync::atomic::{AtomicI64, Ordering};

fn main() {
    let a = AtomicI64::new(10);
    println!("fetch_add(5) returned {}, now {}", a.fetch_add(5, Ordering::Relaxed), a.load(Ordering::Relaxed));
    println!("fetch_sub(3) returned {}, now {}", a.fetch_sub(3, Ordering::Relaxed), a.load(Ordering::Relaxed));
    println!("swap(100) returned {}, now {}", a.swap(100, Ordering::Relaxed), a.load(Ordering::Relaxed));
    println!("fetch_max(40) returned {}, now {}", a.fetch_max(40, Ordering::Relaxed), a.load(Ordering::Relaxed));
    let doubled = a.try_update(Ordering::Relaxed, Ordering::Relaxed, |v| (v < 1000).then_some(v * 2));
    println!("try_update(double below 1000) returned {doubled:?}, now {}", a.load(Ordering::Relaxed));
    println!("into_inner: {}", a.into_inner());
}
$ cargo run -q
fetch_add(5) returned 10, now 15
fetch_sub(3) returned 15, now 12
swap(100) returned 12, now 100
fetch_max(40) returned 100, now 100
try_update(double below 1000) returned Ok(100), now 200
into_inner: 200
```

- `fetch_add(5)` returned `10` and left `15`. `fetch_sub(3)` returned `15` and left `12`.
- `swap(100)` stored `100` whatever was there, and returned the `12`.
- `fetch_max(40)` stored the larger of `100` and `40`: the value stayed `100`. `fetch_min`, `fetch_and`, `fetch_or` and `fetch_xor` work the same way.
- `try_update` takes a closure, and loops: it loads, calls the closure, and tries a `compare_exchange` until no other thread got in between. The closure returns `Some(new)` to store, or `None` to give up. "Returns a Result of Ok(previous_value) if the function returned Some(_), else Err(previous_value)." `100` is below 1000, so it stored `200`, and returned `Ok(100)`. Its sibling `update` takes a closure that always returns a new value, and returns the old one.
- Code written before Rust 1.99 calls it `fetch_update`. That name still works, with a warning: it was deprecated, "renamed to try_update for consistency".
- `into_inner` takes the atomic by value and returns the plain number: no other thread can be using it.

"Atomic types and operations are not guaranteed to be wait-free. This means that operations like fetch_or may be implemented with a compare-and-swap loop." They don't block like a lock, but a thread may retry.

## A stop flag

A flag that tells a thread to stop needs no ordering beyond `Relaxed`: the worker only needs to see `true` sometime, and nothing else depends on it:

```console runnable
$ cat src/main.rs
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::thread;
use std::time::Duration;

static STOP: AtomicBool = AtomicBool::new(false);
static WORK: AtomicU64 = AtomicU64::new(0);

fn main() {
    let worker = thread::spawn(|| {
        while !STOP.load(Ordering::Relaxed) {
            WORK.fetch_add(1, Ordering::Relaxed);
        }
        "the worker saw STOP and returned"
    });

    thread::sleep(Duration::from_millis(50));
    STOP.store(true, Ordering::Relaxed);
    println!("{}", worker.join().unwrap());
    println!("it did some work: {}", WORK.load(Ordering::Relaxed) > 0);
}
$ cargo run -q
the worker saw STOP and returned
it did some work: true
```

- The worker counted in a loop that loaded `STOP` each time round. `main` slept 50 ms, stored `true`, and joined it.
- The worker saw the store, left its loop and returned its message. Any atomic store becomes visible to other threads' loads of the same atomic, whatever the ordering.
- With a plain `static mut bool` instead, the compiler could read it once and loop forever: that's a data race, and the Nomicon says data accesses "are free to be reordered by the compiler on the assumption that the program is single-threaded."

## What Ordering is about

`Relaxed` keeps one atomic's own operations correct. It says nothing about other memory: "In its weakest Ordering::Relaxed, only the memory directly touched by the operation is synchronized." The compiler and the CPU may both reorder a `Relaxed` operation with the reads and writes around it:

- "Compilers fundamentally want to be able to do all sorts of complicated transformations to reduce data dependencies and eliminate dead code. In particular, they may radically change the actual order of events".
- CPUs reorder too, and how much depends on the CPU. "Most notably x86/64 provides strong ordering guarantees, while ARM provides weak ordering guarantees."

That matters when one atomic is a signal about other data. Thread A writes `DATA`, then sets `READY`. Thread B sees `READY` set, and reads `DATA`. With `Relaxed` on both, B may see the flag and still read the old `DATA`. `Release` and `Acquire` are the pair that forbids it:

- `Release`, on a store: "all previous operations become ordered before any load of this value with Acquire (or stronger) ordering. In particular, all previous writes become visible to all threads that perform an Acquire (or stronger) load of this value."
- `Acquire`, on a load: "if the loaded value was written by a store operation with Release (or stronger) ordering, then all subsequent operations become ordered after that store. In particular, all subsequent loads will see data written before the store."

```diagram release-acquire
The release store synchronizes with the acquire load that reads it.
```

- The release store marks the end of one thread's writes, and the acquire load that reads its value is where another thread picks all of them up. The Nomicon: "When thread A releases a location in memory and then thread B subsequently acquires the same location in memory, causality is established."
- The link only exists when the acquire load reads the value the release store wrote. An acquire on a different atomic, or one that reads an older value, gets nothing.
- That's how a `Mutex` works inside: unlocking is a release, and the next `lock` is an acquire. "they’re perfectly suited for acquiring and releasing locks, and ensuring that critical sections don’t overlap."
- `AcqRel` is both, for an operation that loads and stores, such as `compare_exchange`. `SeqCst` is `AcqRel` "with the additional guarantee that all threads see all sequentially consistent operations in the same order."

## Seeing it on ARM

A litmus test tries to catch the reordering happening. The writer stores `DATA = n` and then `FLAG = n`, for n from 1 to twenty million. The reader loads `FLAG`, then `DATA`, and counts a stale read each time it sees a `DATA` older than the `FLAG` it just loaded. That can only happen if the two stores, or the two loads, were seen out of order. `run` takes the orderings for the `FLAG` store and load:

```console runnable
$ cat src/main.rs
use std::sync::atomic::{AtomicU32, Ordering};
use std::thread;

static DATA: AtomicU32 = AtomicU32::new(0);
static FLAG: AtomicU32 = AtomicU32::new(0);
const ROUNDS: u32 = 20_000_000;

// the writer stores DATA = n, then FLAG = n. A reader that sees FLAG = n and then reads an older
// DATA has seen the two stores in the other order: a stale read
fn run(store: Ordering, load: Ordering) -> u32 {
    DATA.store(0, Ordering::SeqCst);
    FLAG.store(0, Ordering::SeqCst);
    thread::scope(|s| {
        s.spawn(move || {
            for n in 1..=ROUNDS {
                DATA.store(n, Ordering::Relaxed);
                FLAG.store(n, store);
            }
        });
        let reader = s.spawn(move || {
            let mut stale = 0;
            loop {
                let flag = FLAG.load(load);
                let data = DATA.load(Ordering::Relaxed);
                if data < flag {
                    stale += 1;
                }
                if flag == ROUNDS {
                    return stale;
                }
            }
        });
        reader.join().unwrap()
    })
}

fn main() {
    println!("Relaxed flag:         {} stale reads", run(Ordering::Relaxed, Ordering::Relaxed));
    println!("Release/Acquire flag: {} stale reads", run(Ordering::Release, Ordering::Acquire));
}
$ cargo run -q --release
Relaxed flag:         0 stale reads
Release/Acquire flag: 0 stale reads
$ for n in 1 2 3; do cargo run -q --release; done
Relaxed flag:         0 stale reads
Release/Acquire flag: 0 stale reads
Relaxed flag:         0 stale reads
Release/Acquire flag: 0 stale reads
Relaxed flag:         0 stale reads
Release/Acquire flag: 0 stale reads
```

- `--release` matters: an optimised build runs the loops fast enough for the threads to overlap millions of times.
- `Relaxed flag: 0 stale reads`, in all four runs: eighty million rounds, and the test never caught a reordering. `uname -m` said `aarch64`, an ARM CPU, which the memory model allows to reorder these stores and loads, but this one didn't, in these runs.
- `Release/Acquire flag: 0 stale reads` means something else. When the reader's acquire load sees `FLAG = n`, the release store that wrote it carries `DATA = n` with it, so `DATA` can only be `n` or later. That zero is a promise, on every CPU and with every compiler. The Relaxed zero is only what happened.

That's what makes ordering bugs hard to find. Nothing in the Relaxed version stops the reordering, and another CPU, another compiler version, or a busier machine may do it. On x86 the Relaxed version would pass every run, because x86 doesn't reorder these stores or these loads, and it would still be wrong: the compiler may reorder `Relaxed` operations on any CPU. "Asking for guarantees that are too weak on strongly-ordered hardware is more likely to happen to work, even though your program is strictly incorrect." Orderings are chosen by working out what the program needs, not by testing until the bug shows.

Which ordering to choose:

- A counter, or a flag that guards nothing but itself: `Relaxed`.
- A flag or pointer that publishes other data: `Release` on the store, `Acquire` on the load.
- When unsure, `SeqCst`. It's never weaker than needed, and on most CPUs costs little more. Locks and channels are simpler still, and the right choice for most code: atomics are for counters, flags and building those.

## Check yourself

```quiz
id: why-atomic
question: "Eight threads share a `static HITS: AtomicUsize`, and each calls `HITS.fetch_add(1, Ordering::Relaxed)` a hundred thousand times. What's the total?"
options:
  - text: "Exactly 800000, every run"
    correct: true
  - text: "Below 800000, because `Relaxed` lets updates get lost"
    why: "`Relaxed` is about other memory. Each `fetch_add` is one indivisible step on `HITS` itself, whatever the ordering."
  - text: "It doesn't compile without a `Mutex` around the atomic"
    why: "Atomics are `Sync`, and change through `&self`. That's what they're for."
explain: "The Nomicon's example of what `Relaxed` is for: \"incrementing a counter can be safely done by multiple threads using a relaxed fetch_add\"."
```

```quiz
id: load-store
question: "`let now = HITS.load(Relaxed); HITS.store(now + 1, Relaxed);` runs on eight threads. Why are updates lost?"
options:
  - text: "Another thread can store between this thread's load and store, and the store writes over it"
    correct: true
  - text: "`Relaxed` stores can be lost by the CPU"
    why: "Every atomic store happens. The problem is the gap between two separate operations."
  - text: "`load` returns a copy that's out of date by the time it's read"
    why: "It can be out of date, but only because of the gap. `fetch_add` reads and writes in one step, with no gap."
explain: "Three runs gave three totals, all short. One read-modify-write operation, `fetch_add`, `try_update` or `compare_exchange`, is the fix."
```

```quiz
id: cas-one
question: "Eight threads each call `CLAIMED.compare_exchange(false, true, AcqRel, Acquire)` on a flag that starts `false`. How many get `Ok`?"
options:
  - text: "Exactly one"
    correct: true
  - text: "Up to eight, if they run at the same moment"
    why: "The compare and the store are one step. After the first store, every other thread finds `true`, and gets `Err(true)`."
  - text: "None, if two of them try at once"
    why: "One always wins: each attempt sees either `false`, and succeeds, or `true`, the first winner's store."
explain: "That's how a one-time claim works with no lock: the thread that got `Ok` knows it was first."
```

```quiz
id: fetch-returns
question: "`let a = AtomicI64::new(10);` Then `a.fetch_add(5, Relaxed)`. What does the call return, and what's in `a`?"
options:
  - text: "It returns 10, and `a` holds 15"
    correct: true
  - text: "It returns 15, and `a` holds 15"
    why: "Every `fetch_` method returns the value from before its change."
  - text: "It returns `()`, and `a` holds 15"
    why: "The old value is the return value: the counter example could use it as a ticket number."
explain: "`swap` returns the old value too, and `try_update` returns `Ok(old)` or `Err(current)`."
```

```quiz
id: relaxed-flag
question: "Thread A writes `DATA` with a `Relaxed` store, then sets `READY` with a `Relaxed` store. Thread B sees `READY` set with a `Relaxed` load, then loads `DATA`. What can B read?"
options:
  - text: "The old `DATA` or the new one: `Relaxed` doesn't order the two stores for B"
    correct: true
  - text: "Always the new `DATA`, since A wrote it first"
    why: "\"In its weakest Ordering::Relaxed, only the memory directly touched by the operation is synchronized.\" The litmus test didn't catch it on this CPU, and a run that passes doesn't make it so."
  - text: "Always the old `DATA`, until B uses `SeqCst`"
    why: "B can read either. Nothing forces the old value, and nothing forces the new one."
explain: "A `Release` store of `READY` and an `Acquire` load of it are the fix: then seeing `READY` means seeing `DATA` too."
```

```quiz
id: release-acquire
question: "A thread's `Acquire` load reads the value another thread stored with `Release`. What does the acquiring thread then see?"
options:
  - text: "Every write the storing thread made before the release store"
    correct: true
  - text: "Only the value of that one atomic"
    why: "That's all `Relaxed` gives. \"all previous writes become visible to all threads that perform an Acquire (or stronger) load of this value.\""
  - text: "Every write any thread made before the load"
    why: "Only the releasing thread's earlier writes. Other threads need their own release-acquire link."
explain: "The diagram's arrow is that link: the store and the load that reads it, and everything before the store comes with it."
```

```quiz
id: x86-hides
question: "A program uses `Relaxed` for a flag that publishes data, and its tests pass on x86. Is it correct?"
options:
  - text: "No: x86's strong ordering hides the bug, and the compiler, or an ARM CPU, may still reorder"
    correct: true
  - text: "Yes: if the tests pass on any CPU, the orderings are right"
    why: "\"Asking for guarantees that are too weak on strongly-ordered hardware is more likely to happen to work, even though your program is strictly incorrect.\""
  - text: "Yes, as long as it's built in debug mode"
    why: "The ordering rules are the same in every profile. Debug builds just reorder less."
explain: "On this lesson's ARM sandbox the Relaxed version passed too, in eighty million rounds. A passing test says the reordering didn't happen that time. Release and Acquire are what the program needs, on every CPU."
```

```quiz
id: seqcst
question: "What does `SeqCst` add to `Acquire` and `Release`?"
options:
  - text: "All threads see all `SeqCst` operations in one order that they agree on"
    correct: true
  - text: "It makes the operation a lock"
    why: "It's still one atomic operation. Nothing waits."
  - text: "Nothing: it's another name for `AcqRel`"
    why: "`SeqCst` is like `AcqRel` \"with the additional guarantee that all threads see all sequentially consistent operations in the same order.\""
explain: "That single order makes `SeqCst` programs easy to reason about. It's the safe default when unsure, and rarely the slow part."
```

```command
id: release-run
question: "Run the package with Cargo, as an optimised build, without Cargo's status lines."
accept: ["cargo run -q --release"]
pattern: '^cargo run (-q --release|--release -q|-qr|-rq|--quiet --release|--release --quiet|-r -q|-q -r)$'
placeholder: cargo run …
```

```command
id: machine-arch
question: "Print the machine's CPU architecture, such as `aarch64` or `x86_64`."
accept: ["uname -m"]
pattern: '^(uname -m|arch)$'
placeholder: …
```

## Practice

```task
id: hit-counter
title: No hit lost
goal: |
  `~/lab/hits` has a library with a `Hits` counter, in `src/lib.rs`: one `AtomicU64` that every thread serving a page adds to. `main` runs eight threads with 100,000 hits each, and prints a total below 800,000, and a different one each run: `hit` loads the count, then stores one more, and another thread's hit can land in between.

  Change `hit` so that no hit is lost, without a lock: `Hits` stays one `AtomicU64`. `cargo run` prints, every time:

  ```
  hits: 800000
  ```
hints:
  - "A `load` then a `store` are two steps. The `fetch_` methods read, change and write in one atomic step."
  - "A counter that nothing else is ordered against needs no more than `Ordering::Relaxed`."
folder: /home/learner/lab/hits
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/hits/Cargo.toml ]; then
    pkg /home/learner/lab/hits
    cat > /home/learner/lab/hits/src/lib.rs <<'RS'
  use std::sync::atomic::{AtomicU64, Ordering};

  /// A count of hits, shared by every thread that serves a page.
  pub struct Hits {
      count: AtomicU64,
  }

  impl Hits {
      pub fn new() -> Hits {
          Hits { count: AtomicU64::new(0) }
      }

      /// Counts one hit.
      pub fn hit(&self) {
          let now = self.count.load(Ordering::Relaxed);
          self.count.store(now + 1, Ordering::Relaxed);
      }

      pub fn total(&self) -> u64 {
          self.count.load(Ordering::Relaxed)
      }
  }
  RS
    cat > /home/learner/lab/hits/src/main.rs <<'RS'
  use hits::Hits;
  use std::thread;

  fn main() {
      let hits = Hits::new();
      thread::scope(|s| {
          for _ in 0..8 {
              s.spawn(|| {
                  for _ in 0..100_000 {
                      hits.hit();
                  }
              });
          }
      });
      println!("hits: {}", hits.total());
  }
  RS
  fi
checks:
  - name: Three runs, and every one counts every hit
    run: |
      cd /home/learner/lab/hits || exit 1
      cargo build -q 2>/var/cache/sy-grade/hits.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hits.err; exit 0; }
      for run in 1 2 3; do timeout 60 ./target/debug/hits; done | sort | uniq -c | sed 's/^ *//'
    expect: "3 hits: 800000"
    timeout: 240
  - name: Hits is one AtomicU64, with no lock
    run: |
      # a test of the learner's library: an AtomicU64 is 8 bytes, and a Mutex<u64> is more
      d=/var/cache/sy-grade/hits
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/hits/src /home/learner/lab/hits/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/size.rs <<'RS'
      #[test]
      fn size() {
          assert_eq!(std::mem::size_of::<hits::Hits>(), 8);
      }
      RS
      if cargo test -q --test size >/dev/null 2>&1; then echo "Hits: 8 bytes"; else echo "Hits: not 8 bytes, or it doesn't build"; fi
      echo "locks in lib.rs: $(grep -c -E 'Mutex|RwLock' /home/learner/lab/hits/src/lib.rs)"
    expect: |
      Hits: 8 bytes
      locks in lib.rs: 0
    timeout: 120
solution: |
  cd /home/learner/lab/hits
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""        let now = self.count.load(Ordering::Relaxed);
          self.count.store(now + 1, Ordering::Relaxed);""", """        self.count.fetch_add(1, Ordering::Relaxed);""")
  open(p, "w").write(t)
  PY
  cargo run
```

```task
id: claim-once
title: One winner
goal: |
  `~/lab/claim` has a library with a `Prize`, in `src/lib.rs`, that only one caller may take. `main` starts eight threads together, each calling `claim`, and counts the winners: there are eight. `claim` loads the flag, sees it's free, takes 50 ms to wrap the prize, and only then stores `true`, so every thread sees the flag free.

  Change `claim` so that exactly one caller gets `true`, however the threads race. `cargo run` prints, every time:

  ```
  winners: 1
  claimed again: false
  ```
hints:
  - "Seeing that the flag is `false` and setting it to `true` have to be one atomic step: `compare_exchange(false, true, ...)` does both, and returns `Err` when the flag wasn't `false`."
  - "Take the flag first, then wrap the prize."
folder: /home/learner/lab/claim
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/claim/Cargo.toml ]; then
    pkg /home/learner/lab/claim
    cat > /home/learner/lab/claim/src/lib.rs <<'RS'
  use std::sync::atomic::{AtomicBool, Ordering};
  use std::thread;
  use std::time::Duration;

  /// A prize only one caller may take.
  pub struct Prize {
      taken: AtomicBool,
  }

  impl Prize {
      pub fn new() -> Prize {
          Prize { taken: AtomicBool::new(false) }
      }

      /// True for the one caller that takes the prize, false for everyone else.
      pub fn claim(&self) -> bool {
          if self.taken.load(Ordering::Acquire) {
              return false;
          }
          // wrapping the prize takes a while
          thread::sleep(Duration::from_millis(50));
          self.taken.store(true, Ordering::Release);
          true
      }
  }
  RS
    cat > /home/learner/lab/claim/src/main.rs <<'RS'
  use claim::Prize;
  use std::sync::Barrier;
  use std::thread;

  fn main() {
      let prize = Prize::new();
      let start = Barrier::new(8);

      let winners = thread::scope(|s| {
          let handles: Vec<_> = (0..8)
              .map(|_| {
                  s.spawn(|| {
                      start.wait();
                      prize.claim()
                  })
              })
              .collect();
          handles.into_iter().map(|h| h.join().unwrap()).filter(|&won| won).count()
      });
      println!("winners: {winners}");
      println!("claimed again: {}", prize.claim());
  }
  RS
  fi
checks:
  - name: Five runs, and every one has one winner
    run: |
      cd /home/learner/lab/claim || exit 1
      cargo build -q 2>/var/cache/sy-grade/claim.err || { grep -m 1 -E '^error' /var/cache/sy-grade/claim.err; exit 0; }
      for run in 1 2 3 4 5; do timeout 30 ./target/debug/claim; done | sort | uniq -c | sed 's/^ *//'
    expect: |
      5 claimed again: false
      5 winners: 1
    timeout: 240
  - name: Sixty-four threads, twenty prizes, one winner each
    run: |
      # a test of the learner's library, with more threads than main has
      d=/var/cache/sy-grade/claim
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/claim/src /home/learner/lab/claim/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/many.rs <<'RS'
      use claim::Prize;
      use std::sync::Barrier;
      use std::thread;

      #[test]
      fn many() {
          for round in 0..20 {
              let prize = Prize::new();
              let start = Barrier::new(64);
              let winners = thread::scope(|s| {
                  let handles: Vec<_> = (0..64)
                      .map(|_| {
                          s.spawn(|| {
                              start.wait();
                              prize.claim()
                          })
                      })
                      .collect();
                  handles.into_iter().map(|h| h.join().unwrap()).filter(|&won| won).count()
              });
              assert_eq!(winners, 1, "round {round}");
          }
      }
      RS
      if timeout 100 cargo test -q --test many >/dev/null 2>&1; then echo "one winner every round"; else echo "a round hasn't one winner"; fi
    expect: "one winner every round"
    timeout: 180
solution: |
  cd /home/learner/lab/claim
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""        if self.taken.load(Ordering::Acquire) {
              return false;
          }
          // wrapping the prize takes a while
          thread::sleep(Duration::from_millis(50));
          self.taken.store(true, Ordering::Release);
          true""", """        if self
              .taken
              .compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire)
              .is_err()
          {
              return false;
          }
          // wrapping the prize takes a while
          thread::sleep(Duration::from_millis(50));
          true""")
  open(p, "w").write(t)
  PY
  cargo run
```

```task
id: seat-booking
title: The last seat
goal: |
  `~/lab/seats` has a library with `Seats`, in `src/lib.rs`: a count of seats left, which many threads book from. `book` checks that the count is above 0, then takes one off. Between the check and the take, another thread can take the last seat too: then the count goes below 0, which for a `u32` wraps around to 4294967295, and more seats are booked than there were.

  Change `book` so that the check and the take are one atomic step: it takes a seat only if one is left, and returns whether it did. `main` has eight threads each try to book twenty of a hundred seats, and `cargo run` prints, every time:

  ```
  booked: 100
  refused: 60
  seats left: 0
  ```
hints:
  - "`try_update` runs a closure on the current value, and stores what it returns, in one atomic step, retrying if another thread changed the value meanwhile. The closure returns `None` to store nothing, and then `try_update` returns `Err`."
  - "`u32::checked_sub` returns `None` instead of going below 0."
folder: /home/learner/lab/seats
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/seats/Cargo.toml ]; then
    pkg /home/learner/lab/seats
    cat > /home/learner/lab/seats/src/lib.rs <<'RS'
  use std::sync::atomic::{AtomicU32, Ordering};

  /// Seats left to book, shared by every thread that books.
  pub struct Seats {
      left: AtomicU32,
  }

  impl Seats {
      pub fn new(seats: u32) -> Seats {
          Seats { left: AtomicU32::new(seats) }
      }

      /// Books one seat: true if there was one, false if they're all gone.
      pub fn book(&self) -> bool {
          if self.left.load(Ordering::Relaxed) > 0 {
              self.left.fetch_sub(1, Ordering::Relaxed);
              true
          } else {
              false
          }
      }

      pub fn left(&self) -> u32 {
          self.left.load(Ordering::Relaxed)
      }
  }
  RS
    cat > /home/learner/lab/seats/src/main.rs <<'RS'
  use seats::Seats;
  use std::thread;

  fn main() {
      let seats = Seats::new(100);
      let booked: usize = thread::scope(|s| {
          let handles: Vec<_> = (0..8)
              .map(|_| s.spawn(|| (0..20).filter(|_| seats.book()).count()))
              .collect();
          handles.into_iter().map(|h| h.join().unwrap()).sum()
      });
      println!("booked: {booked}");
      println!("refused: {}", 8 * 20 - booked);
      println!("seats left: {}", seats.left());
  }
  RS
  fi
checks:
  - name: cargo run books exactly the hundred seats
    run: |
      cd /home/learner/lab/seats || exit 1
      cargo run -q 2>/var/cache/sy-grade/seats.err || grep -m 1 -E '^error' /var/cache/sy-grade/seats.err
    expect: |
      booked: 100
      refused: 60
      seats left: 0
    timeout: 120
  - name: Threads racing for the last seat never both get it
    run: |
      # a test of the learner's library: a few seats, one at a time, then 2000 rounds of threads released together to book the one seat
      d=/var/cache/sy-grade/seats
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/seats/src /home/learner/lab/seats/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/race.rs <<'RS'
      use seats::Seats;
      use std::hint::spin_loop;
      use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
      use std::thread;

      #[test]
      fn race() {
          let few = Seats::new(2);
          assert_eq!((few.book(), few.book(), few.book(), few.left()), (true, true, false, 0));
          let threads = thread::available_parallelism().map_or(4, |n| n.get()).clamp(2, 8);
          for round in 0..2000 {
              let seats = Seats::new(1);
              let ready = AtomicUsize::new(0);
              let go = AtomicBool::new(false);
              let booked: usize = thread::scope(|s| {
                  let handles: Vec<_> = (0..threads)
                      .map(|_| {
                          s.spawn(|| {
                              ready.fetch_add(1, Ordering::SeqCst);
                              while !go.load(Ordering::Acquire) {
                                  spin_loop();
                              }
                              usize::from(seats.book())
                          })
                      })
                      .collect();
                  while ready.load(Ordering::SeqCst) < threads {
                      spin_loop();
                  }
                  go.store(true, Ordering::Release);
                  handles.into_iter().map(|h| h.join().unwrap()).sum()
              });
              assert_eq!((booked, seats.left()), (1, 0), "round {round}, {threads} threads");
          }
      }
      RS
      if timeout 100 cargo test -q --test race >/dev/null 2>&1; then echo "never more than there are"; else echo "too many, or too few"; fi
    expect: "never more than there are"
    timeout: 180
solution: |
  cd /home/learner/lab/seats
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""        if self.left.load(Ordering::Relaxed) > 0 {
              self.left.fetch_sub(1, Ordering::Relaxed);
              true
          } else {
              false
          }""", """        self.left
              .try_update(Ordering::Relaxed, Ordering::Relaxed, |left| left.checked_sub(1))
              .is_ok()""")
  open(p, "w").write(t)
  PY
  cargo run
```
