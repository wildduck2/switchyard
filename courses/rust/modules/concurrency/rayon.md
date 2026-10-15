---
id: rayon
title: "Rayon"
summary: "Rayon is a crate that runs iterators in parallel: change `iter()` to `par_iter()`, and the work is shared between a pool of threads, one per CPU, with no data races. This lesson adds rayon to a package and counts primes with `iter` and with `par_iter` to compare the times. It sizes the pool with `RAYON_NUM_THREADS`, sees which results keep their order, and sorts in parallel. Then it splits work in two with `rayon::join`, spawns tasks that borrow from the stack with `rayon::scope`, builds a pool of its own, and reads the error for a closure that isn't safe to share."
minutes: 40
objectives:
  - "Add rayon to a package, and turn an iterator into a parallel one with `par_iter` and `into_par_iter`"
  - "Explain rayon's global pool, its size, and `RAYON_NUM_THREADS`"
  - "Say which parallel results keep their order, such as `collect`, and which don't, such as `for_each`"
  - "Split work recursively with `rayon::join`, with a cutoff below which it runs sequentially"
  - "Spawn borrowing tasks with `rayon::scope`, and run work in a pool of its own with `ThreadPoolBuilder` and `install`"
  - "Read the error for a closure that captures something not `Sync`, and fix it with an atomic or a reduction"
sources:
  - title: "rayon"
    url: https://docs.rs/rayon
  - title: "rayon, Function rayon::join"
    url: https://docs.rs/rayon/latest/rayon/fn.join.html
  - title: "rayon, Trait rayon::iter::ParallelIterator"
    url: https://docs.rs/rayon/latest/rayon/iter/trait.ParallelIterator.html
resources:
  - title: "rayon, Struct rayon::ThreadPoolBuilder"
    url: https://docs.rs/rayon/latest/rayon/struct.ThreadPoolBuilder.html
    kind: reference
    note: "Building a pool: its number of threads, their names and stack size, and `build_global` for configuring the global pool."
  - title: "rayon, Function rayon::scope"
    url: https://docs.rs/rayon/latest/rayon/fn.scope.html
    kind: reference
    note: "Spawning any number of tasks that borrow from the stack, and how a scope's lifetime runs from its body to its last task."
  - title: "Rayon: data parallelism in Rust, by Niko Matsakis"
    url: https://smallcultfollowing.com/babysteps/blog/2015/12/18/rayon-data-parallelism-in-rust/
    kind: article
    note: "The post that introduced rayon: `join`, work stealing, and why the borrow checker makes it data-race free."
---

## Adding rayon

"Rayon is a data-parallelism library that makes it easy to convert sequential computations into parallel. It is lightweight and convenient for introducing parallelism into existing code. It guarantees data-race free executions and takes advantage of parallelism when sensible, based on work-load at runtime." It's a crate on crates.io, so the first step is to add it:

```console runnable
$ cargo new parallel
    Creating binary (application) `parallel` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo add rayon
    Updating crates.io index
      Adding rayon v1.12.0 to dependencies
             Features:
             - web_spin_lock
    Updating crates.io index
     Locking 6 packages to highest Rust 1.99.0 compatible versions
$ sed -n '/^\[dependencies\]/,$p' Cargo.toml
[dependencies]
rayon = "1.12.0"
```

- `cargo add rayon` found the newest version on crates.io and added it to `[dependencies]`, with its features listed.
- `rayon = "1.12.0"` in `Cargo.toml` is a caret requirement, the default: any `1.x` from that version up.

## par_iter

"Parallel iterators make it easy to write iterator-like chains that execute in parallel: typically all you have to do is convert the first .iter() (or iter_mut(), into_iter(), etc) method into par_iter() (or par_iter_mut(), into_par_iter(), etc)." The methods come from traits, which `use rayon::prelude::*` brings in. This program counts the primes up to three million twice, with `iter` and with `par_iter`:

```console runnable
$ cat src/main.rs
use rayon::prelude::*;
use std::time::Instant;

// a deliberately slow check, so that there is work to share
fn is_prime(n: u64) -> bool {
    n >= 2 && (2..n).take_while(|d| d * d <= n).all(|d| n % d != 0)
}

fn main() {
    let numbers: Vec<u64> = (1..=3_000_000).collect();

    let start = Instant::now();
    let count = numbers.iter().filter(|&&n| is_prime(n)).count();
    println!("iter:     {count} primes in {:.2?}", start.elapsed());

    let start = Instant::now();
    let count = numbers.par_iter().filter(|&&n| is_prime(n)).count();
    println!("par_iter: {count} primes in {:.2?}", start.elapsed());
}
$ cargo run -q --release
iter:     216816 primes in 170.61ms
par_iter: 216816 primes in 98.93ms
$ nproc
4
```

- Both lines found the same count. The only change in the second chain is `par_iter()`.
- `par_iter` took 98.93ms, against 170.61ms for `iter`: about 1.7 times faster. The pool has two threads, as the next section shows, so twice as fast is the most to hope for, and sharing out the items costs a little.
- `nproc` printed 4, yet the pool has two threads. The next section says why.
- The times change from run to run, and with what else the machine is doing.
- `--release` matters for a timing: a debug build is many times slower, and its times say little about the real program.
- The closure is the same, `|&&n| is_prime(n)`. Rayon called it from several threads at once, which is fine: it only reads `n`.

## The pool

Rayon doesn't start a thread per item. It keeps a pool of worker threads, made on first use, and shares the items between them. Its size is "the RAYON_NUM_THREADS environment variable (if set), or the number of logical CPUs (otherwise)". Rayon counts the CPUs with `std::thread::available_parallelism`, the function from the first lesson:

```console runnable
$ cat src/main.rs
use rayon::prelude::*;
use std::collections::BTreeSet;
use std::sync::Mutex;

fn main() {
    println!("threads in the pool: {}", rayon::current_num_threads());

    // which pool threads did some of the work
    let seen = Mutex::new(BTreeSet::new());
    (0..10_000).into_par_iter().for_each(|_| {
        if let Some(index) = rayon::current_thread_index() {
            seen.lock().unwrap().insert(index);
        }
    });
    println!("threads that worked: at most {}", seen.lock().unwrap().len());
    println!("main's index: {:?}", rayon::current_thread_index());
}
$ cargo run -q
threads in the pool: 2
threads that worked: at most 2
main's index: None
$ RAYON_NUM_THREADS=1 cargo run -q
threads in the pool: 1
threads that worked: at most 1
main's index: None
```

- `rayon::current_num_threads()` gave the pool's size: 2, what `available_parallelism` returned in the first lesson. `nproc` printed 4, the CPUs the sandbox can run on, but its quota is two CPUs' worth of time, and `available_parallelism` counts the quota.
- `current_thread_index` "If called from a Rayon worker thread, returns the index of that thread within its current pool; if not called from a Rayon thread, returns None." The `for_each` collected the indexes that did some of the work: at most the pool's size.
- `main's index: None`: `main` isn't one of rayon's threads. While a parallel iterator runs, the thread that started it waits for the pool.
- With `RAYON_NUM_THREADS=1`, the pool had 1 thread, and it did all the work. The program is the same; only the pool changed. `RAYON_NUM_THREADS` can be larger than the number of CPUs too, but the extra threads then take turns on the same CPUs.

## What keeps its order

A parallel iterator splits its items between threads, so the threads finish in any order. What comes out depends on the method:

```console runnable
$ cat src/main.rs
use rayon::prelude::*;
use std::thread;
use std::time::Duration;

// 10ms of pretend work, so that both threads are busy at once
fn work() {
    thread::sleep(Duration::from_millis(10));
}

fn main() {
    let words = vec!["alpha", "beta", "gamma", "delta", "epsilon", "zeta"];

    let lengths: Vec<usize> = words.par_iter().map(|w| { work(); w.len() }).collect();
    println!("collect keeps the order: {lengths:?}");

    let joined: String = words.par_iter().map(|w| w.to_uppercase()).collect::<Vec<_>>().join(" ");
    println!("{joined}");

    print!("for_each runs in any order:");
    words.par_iter().for_each(|w| {
        work();
        print!(" {w}");
    });
    println!();
}
$ cargo run -q
collect keeps the order: [5, 4, 5, 5, 7, 4]
ALPHA BETA GAMMA DELTA EPSILON ZETA
for_each runs in any order: delta alpha epsilon beta zeta gamma
$ for n in 1 2 3; do cargo run -q | tail -1; done
for_each runs in any order: delta alpha beta epsilon zeta gamma
for_each runs in any order: delta alpha beta epsilon gamma zeta
for_each runs in any order: delta alpha epsilon beta zeta gamma
```

- `work` sleeps for 10 milliseconds, so that each call takes long enough for both threads to be busy at once.
- `collect` into a `Vec` kept the order: `[5, 4, 5, 5, 7, 4]`, the lengths of the words in order, although the two threads finished their words at different times. A parallel iterator over a `Vec` knows each item's position, and puts each result back in it.
- The uppercase words came out in order too: `collect` again, then `join` on the `Vec`.
- `for_each` printed in whatever order the threads ran. The four runs printed three different orders, and none was the words' order: it "Executes OP on each item produced by the iterator, in parallel", with no order between the calls.
- In every run, alpha came before beta and beta before gamma, and delta before epsilon before zeta. Here each thread took half the words, and went through its half in order. Only how the two halves interleaved changed.
- `sum`, `count`, `max` and the like give the same answer whatever order the threads finish in.

## Sorting in parallel

Slices get parallel versions of their sorts, `par_sort`, `par_sort_unstable` and their `_by` and `_by_key` forms:

```console runnable
$ cat src/main.rs
use rayon::prelude::*;

fn main() {
    // a scrambled list of the numbers 0 to 4_999_999
    let mut numbers: Vec<u64> = (0..5_000_000u64).map(|n| n * 2_654_435_761 % 5_000_000).collect();
    numbers.par_sort_unstable();
    numbers.dedup();
    println!("{} distinct numbers, first {:?}, last {:?}", numbers.len(), &numbers[..3], numbers.last());
    let sum: u64 = numbers.par_iter().sum();
    println!("sum: {sum}");
}
$ cargo run -q --release
5000000 distinct numbers, first [0, 1, 2], last Some(4999999)
sum: 12499997500000
```

- The numbers were a scrambled list of 0 to 4999999, five million of them. `par_sort_unstable` sorted it on the pool, and `dedup` found no duplicates: `5000000 distinct numbers`.
- First `[0, 1, 2]`, last `Some(4999999)`, and the sum is 12499997500000, the sum of 0 to 4999999.
- `_unstable`, as in std, may reorder equal elements. `par_sort` keeps them in order, and is a little slower.

## join

Under the iterators is one function: `join` "Takes two closures and potentially runs them in parallel. It returns a pair of the results from those closures." A recursive sum splits a slice in half until the pieces are small:

```console runnable
$ cat src/main.rs
// the sum of a slice: halves added in parallel, small pieces added in a loop
fn sum(values: &[u64]) -> u64 {
    if values.len() <= 10_000 {
        return values.iter().sum();
    }
    let (left, right) = values.split_at(values.len() / 2);
    let (a, b) = rayon::join(|| sum(left), || sum(right));
    a + b
}

fn main() {
    let values: Vec<u64> = (1..=10_000_000).collect();
    println!("sum: {}", sum(&values));
    println!("check: {}", 10_000_000u64 * 10_000_001 / 2);
}
$ cargo run -q --release
sum: 50000005000000
check: 50000005000000
```

- `sum` split the slice at its middle, and passed the halves to `rayon::join`, each to `sum` again. Below 10,000 values it added them in a loop.
- `sum` and `check` match: 50000005000000, the sum of 1 to ten million.
- "the Rayon runtime uses a fixed pool of worker threads and attempts to only execute code in parallel when there are idle CPUs to handle it." `join` runs the first closure on the current thread, and offers the second to the pool. If no thread is idle to take it, the current thread runs it afterwards: that's "work stealing".
- The cutoff keeps the pieces from getting too small: below it, splitting and offering the halves would cost more than adding them.

`join` is for work that uses the CPU. "If you do perform I/O, and that I/O should block (e.g., waiting for a network request), the overall performance may be poor." A blocked closure holds one of the pool's few threads.

## scope

`rayon::scope` is `thread::scope` for the pool: "Creates a “fork-join” scope s and invokes the closure with a reference to s. This closure can then spawn asynchronous tasks into s." The tasks can borrow from the stack, since `scope` waits for them:

```console runnable
$ cat src/main.rs
fn main() {
    let text = String::from("one two three four five six seven");
    let words: Vec<&str> = text.split(' ').collect();
    let mut first_half = 0;
    let mut second_half = 0;

    // tasks in a rayon scope borrow from the stack, like std's thread::scope
    rayon::scope(|s| {
        let (a, b) = words.split_at(words.len() / 2);
        s.spawn(|_| first_half = a.iter().map(|w| w.len()).sum());
        s.spawn(|_| second_half = b.iter().map(|w| w.len()).sum());
    });

    println!("letters: {first_half} + {second_half} = {}", first_half + second_half);
}
$ cargo run -q
letters: 11 + 16 = 27
```

- `s.spawn` took a closure with one argument, the scope, for spawning more tasks from inside a task. These two don't use it, so it's `|_|`.
- Each task borrowed half of `words`, and wrote a different local: `first_half` and `second_half`. After `scope` returned, `main` read both.
- "scope() is a more flexible building block compared to join(), since a loop can be used to spawn any number of tasks without recursing."

## A pool of its own

`ThreadPoolBuilder` makes a separate pool: "Used to create a new ThreadPool or to configure the global rayon thread pool." `install` runs a closure in it, and the parallel iterators inside use that pool:

```console runnable
$ cat src/main.rs
use rayon::prelude::*;

fn main() {
    let pool = rayon::ThreadPoolBuilder::new().num_threads(3).build().unwrap();

    let (threads, total) = pool.install(|| {
        let total: u64 = (1..=1000u64).into_par_iter().sum();
        (rayon::current_num_threads(), total)
    });
    println!("in the pool: {threads} threads, total {total}");
    println!("outside it: {} threads", rayon::current_num_threads());
}
$ cargo run -q
in the pool: 3 threads, total 500500
outside it: 2 threads
```

- `num_threads(3)` made a pool of 3 threads. Inside `install`, `current_num_threads()` said 3, and the parallel sum ran on those three.
- Outside it, `current_num_threads()` gave the global pool's size again, 2.
- A separate pool keeps one kind of work from taking every core, such as a background job next to a server's requests.

## Closures that are shared

A parallel iterator calls one closure from several threads at once, so the closure has to be `Sync`, and everything it captures by reference too. A `Cell` isn't:

```console runnable
$ cat src/main.rs
use rayon::prelude::*;
use std::cell::Cell;

fn main() {
    let count = Cell::new(0);
    (0..100).into_par_iter().for_each(|_| count.set(count.get() + 1));
    println!("{}", count.get());
}
$ cargo build -q
error[E0277]: `Cell<i32>` cannot be shared between threads safely
   --> src/main.rs:6:39
    |
  6 |     (0..100).into_par_iter().for_each(|_| count.set(count.get() + 1));
    |                              -------- ---^^^^^^^^^^^^^^^^^^^^^^^^^^^
    |                              |        |
    |                              |        `Cell<i32>` cannot be shared between threads safely
    |                              |        within this `{closure@src/main.rs:6:39: 6:42}`
    |                              required by a bound introduced by this call
    |
    = help: within `{closure@src/main.rs:6:39: 6:42}`, the trait `Sync` is not implemented for `Cell<i32>`
    = note: if you want to do aliasing and mutation between multiple threads, use `std::sync::RwLock` or `std::sync::atomic::AtomicI32` instead
    = note: required because it appears within the type `&Cell<i32>`
note: required because it's used within this closure
   --> src/main.rs:6:39
    |
  6 |     (0..100).into_par_iter().for_each(|_| count.set(count.get() + 1));
    |                                       ^^^
note: required by a bound in `rayon::iter::ParallelIterator::for_each`
   --> /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/rayon-1.12.0/src/iter/mod.rs:376:30
    |
374 |     fn for_each<OP>(self, op: OP)
    |        -------- required by a bound in this associated function
375 |     where
376 |         OP: Fn(Self::Item) + Sync + Send,
    |                              ^^^^ required by this bound in `ParallelIterator::for_each`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `parallel` (bin "parallel") due to 1 previous error
$ cat src/main.rs
use rayon::prelude::*;
use std::sync::atomic::{AtomicI32, Ordering};

fn main() {
    let count = AtomicI32::new(0);
    (0..100).into_par_iter().for_each(|_| {
        count.fetch_add(1, Ordering::Relaxed);
    });
    println!("{}", count.into_inner());

    // or, without anything shared
    let count: i32 = (0..100).into_par_iter().map(|_| 1).sum();
    println!("{count}");
}
$ cargo run -q
100
100
```

- `error[E0277]: `Cell<i32>` cannot be shared between threads safely`. `for_each` requires `OP: Fn(Self::Item) + Sync + Send`, and the closure captures `&count`, a `&Cell<i32>`, which is `Send` only when `Cell<i32>` is `Sync`.
- This is the data race rayon promises to prevent: two threads doing `count.set(count.get() + 1)` at once would lose updates, as the load-then-store counter did.
- The second note names the fix: an `AtomicI32`, whose `fetch_add` works through `&`, gave 100. Better still is not to share at all: `map(|_| 1).sum()` gave 100 too, each thread adding up its own items and rayon adding up the sums.

Rayon programs are fastest with nothing shared between the items: each thread works on its own part, and rayon combines the results.

## Check yourself

```quiz
id: par-iter-change
question: "`numbers.iter().filter(|&&n| is_prime(n)).count()` runs on one thread. What makes it run on rayon's pool?"
options:
  - text: "`use rayon::prelude::*;`, and `par_iter()` in place of `iter()`"
    correct: true
  - text: "Wrapping the chain in `thread::scope`"
    why: "That gives threads to spawn, but the iterator still runs on one of them. Rayon's iterators share the items out."
  - text: "`par_iter()` alone, with no `use`"
    why: "`par_iter` is a method of a trait in rayon's prelude. Without the `use` the compiler doesn't find it."
explain: "The rest of the chain stays the same. `into_par_iter` and `par_iter_mut` are the parallel `into_iter` and `iter_mut`."
```

```quiz
id: pool-size
question: "How many threads are in rayon's global pool, by default?"
options:
  - text: "`RAYON_NUM_THREADS`, if it's set, or the number of CPUs the program may use"
    correct: true
  - text: "One per item in the iterator"
    why: "Rayon shares the items between a fixed pool. A thread per item would cost far more than the work."
  - text: "The number that `nproc` prints"
    why: "`nproc` printed 4, and the pool had 2. Rayon asks `available_parallelism`, which counts the sandbox's quota of two CPUs."
explain: "A separate pool, built with `ThreadPoolBuilder::new().num_threads(n)`, has its own size."
```

```quiz
id: collect-order
question: "`words.par_iter().map(|w| w.len()).collect::<Vec<_>>()`. In what order are the lengths?"
options:
  - text: "The words' order, whichever thread finished first"
    correct: true
  - text: "The order the threads finished in"
    why: "That's `for_each`. `collect` puts each result at its item's position."
  - text: "Sorted, smallest first"
    why: "Nothing sorts them. `[5, 4, 5, 5, 7, 4]` follows the words."
explain: "Indexed parallel iterators, over a `Vec`, a slice or a range, know each item's position, and `collect` uses it."
```

```quiz
id: for-each-order
question: "`words.par_iter().for_each(|w| print!(\" {w}\"))` runs three times. What's printed?"
options:
  - text: "All the words each time, possibly in a different order each time"
    correct: true
  - text: "The words in order, since `par_iter` keeps it"
    why: "The calls run at the same time on several threads. None of the four runs printed the words in order."
  - text: "Some of the words, since threads can skip items"
    why: "Every item is visited exactly once. Only the order changes."
explain: "To get results in order, `map` and `collect`, then print from the `Vec`."
```

```quiz
id: join-runs
question: "Inside rayon's pool, `rayon::join(a, b)` is called. What happens to `b`?"
options:
  - text: "It's offered to the pool. An idle thread may steal it; otherwise the calling thread runs it after `a`"
    correct: true
  - text: "A new thread is spawned for it"
    why: "Rayon keeps a fixed pool, and \"the implementation is quite different and incurs very low overhead.\""
  - text: "It always runs after `a`, on the same thread"
    why: "Only when no thread is idle to steal it. That's why `join` \"potentially\" runs them in parallel."
explain: "Work stealing is why `join` costs little: when the pool is busy, it costs about as much as calling `a` and `b` in turn."
```

```quiz
id: join-cutoff
question: "Why does the recursive `sum` add slices of 10,000 values or fewer in a plain loop instead of splitting them further?"
options:
  - text: "Splitting and offering a half costs more than adding a small piece"
    correct: true
  - text: "`rayon::join` panics on slices shorter than 10,000"
    why: "`join` takes any closures. The cutoff is about cost, not correctness."
  - text: "Small slices can't be split with `split_at`"
    why: "`split_at` works on any slice. Without the cutoff, the recursion would go all the way down to one value."
explain: "With enough pieces to keep every core busy, the rest is overhead. The practice task uses 1000 as its cutoff."
```

```quiz
id: cell-closure
question: "`(0..100).into_par_iter().for_each(|_| count.set(count.get() + 1))`, where `count` is a `Cell<i32>`. What does the compiler say?"
options:
  - text: "E0277: `Cell<i32>` cannot be shared between threads safely"
    correct: true
  - text: "Nothing: it compiles, and prints 100"
    why: "The closure is called from several threads at once, so it has to be `Sync`, and `&Cell<i32>` isn't."
  - text: "It compiles, and may print less than 100"
    why: "That's what would happen without the check. Rayon's bounds turn the data race into a compile error."
explain: "An atomic counter, or better, `count()` on the iterator, fixes it."
```

```quiz
id: install
question: "What does `pool.install(|| (1..=1000u64).into_par_iter().sum::<u64>())` do?"
options:
  - text: "Runs the closure in `pool`, so the parallel sum uses `pool`'s threads instead of the global pool's"
    correct: true
  - text: "Adds `pool`'s threads to the global pool"
    why: "The pools stay separate. Outside `install`, `current_num_threads()` gave the global pool's size again."
  - text: "Makes `pool` the global pool from then on"
    why: "That's `ThreadPoolBuilder::build_global`. `install` lasts as long as its closure."
explain: "`install` returns the closure's value, here the sum."
```

```command
id: add-rayon
question: "Add the `rayon` crate to the package's dependencies, with Cargo."
accept: ["cargo add rayon"]
pattern: '^cargo add rayon(@[0-9.]+)?$'
placeholder: cargo …
```

```command
id: one-thread
question: "Run the package with Cargo, quietly, with rayon's global pool limited to one thread."
accept: ["RAYON_NUM_THREADS=1 cargo run -q"]
pattern: '^RAYON_NUM_THREADS=1 cargo run (-q|--quiet)$'
placeholder: … cargo run -q
```

## Practice

```task
id: par-primes
title: Primes on the pool
goal: |
  `~/lab/primes` counts the primes up to two million, one number at a time, on the main thread. The library, `src/lib.rs`, has `is_prime`, and `workers`, which says how many threads have called `is_prime`. Don't change the library.

  Add rayon to the package, and change `main` so that the numbers are checked in parallel, on rayon's pool. `cargo run` prints:

  ```
  primes up to 2000000: 148933
  ```

  and on stderr, how many threads checked numbers.
hints:
  - "`cargo add rayon` adds it. `use rayon::prelude::*;` brings in `into_par_iter`, which a range has."
folder: /home/learner/lab/primes
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/primes/Cargo.toml ]; then
    pkg /home/learner/lab/primes
    cat > /home/learner/lab/primes/src/lib.rs <<'RS'
  use std::cell::Cell;
  use std::sync::atomic::{AtomicUsize, Ordering};

  thread_local! {
      static COUNTED: Cell<bool> = const { Cell::new(false) };
  }
  static WORKERS: AtomicUsize = AtomicUsize::new(0);

  /// Whether `n` is prime. Counts each thread that calls it, once.
  pub fn is_prime(n: u64) -> bool {
      COUNTED.with(|counted| {
          if !counted.replace(true) {
              WORKERS.fetch_add(1, Ordering::Relaxed);
          }
      });
      n >= 2 && (2..n).take_while(|d| d * d <= n).all(|d| n % d != 0)
  }

  /// How many threads have called `is_prime`.
  pub fn workers() -> usize {
      WORKERS.load(Ordering::Relaxed)
  }
  RS
    cat > /home/learner/lab/primes/src/main.rs <<'RS'
  fn main() {
      let count = (1..=2_000_000u64).filter(|&n| primes::is_prime(n)).count();
      println!("primes up to 2000000: {count}");
      eprintln!("threads that checked: {}", primes::workers());
  }
  RS
  fi
checks:
  - name: rayon is a dependency
    run: |
      cd /home/learner/lab/primes || exit 1
      sed -n '/^\[dependencies\]/,/^\[/p' Cargo.toml | grep -o '^rayon' || echo "rayon isn't in [dependencies]"
    expect: "rayon"
    timeout: 30
  - name: cargo run counts the primes
    run: |
      cd /home/learner/lab/primes || exit 1
      cargo run -q 2>/var/cache/sy-grade/primes.err || grep -m 1 -E '^error' /var/cache/sy-grade/primes.err
    expect: "primes up to 2000000: 148933"
    timeout: 300
  - name: In a pool of four, more than one thread checks, and none outside it
    run: |
      cd /home/learner/lab/primes || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      n=$(RAYON_NUM_THREADS=4 ./target/debug/primes 2>&1 >/dev/null | sed -n 's/^threads that checked: //p')
      if [ "${n:-0}" -ge 2 ] && [ "${n:-0}" -le 4 ]; then echo "two to four threads checked"; else echo "$n threads checked"; fi
    expect: "two to four threads checked"
    timeout: 300
solution: |
  cd /home/learner/lab/primes
  cargo add rayon
  cat > src/main.rs <<'RS'
  use rayon::prelude::*;

  fn main() {
      let count = (1..=2_000_000u64).into_par_iter().filter(|&n| primes::is_prime(n)).count();
      println!("primes up to 2000000: {count}");
      eprintln!("threads that checked: {}", primes::workers());
  }
  RS
  cargo run
```

```task
id: join-largest
title: Halves in parallel
goal: |
  `~/lab/maxsplit` has a library, with `largest(values)`, in `src/lib.rs`: the largest of a slice of `i64`s, or `None` for an empty one. It hands the whole slice to `scan`, from `src/scan.rs`, which is meant for chunks of 1000 values or fewer, and keeps the length of each chunk it's given. Don't change `scan.rs`. Rayon is already a dependency.

  Write `largest` so that:

  - a slice of 1000 values or fewer goes to `scan`, on the current thread;
  - a longer slice is split at its middle, `values.len() / 2`, and the two halves are done in parallel with `rayon::join`, each by `largest` again.

  `cargo run` prints:

  ```
  largest of a million: Some(999999)
  largest of none: None
  chunks scanned: 1025
  ```
hints:
  - "`split_at(mid)` gives the two halves. `rayon::join(|| a(), || b())` runs both closures, maybe on two threads, and returns both results."
  - "`Option<i64>` compares with `None` below every `Some`, so `a.max(b)` picks the larger half's answer."
folder: /home/learner/lab/maxsplit
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/maxsplit/Cargo.toml ]; then
    pkg /home/learner/lab/maxsplit
    echo 'rayon = "1.12.0"' >> /home/learner/lab/maxsplit/Cargo.toml
    cat > /home/learner/lab/maxsplit/src/scan.rs <<'RS'
  use std::sync::Mutex;

  /// The length of every chunk `scan` was given.
  pub static SCANNED: Mutex<Vec<usize>> = Mutex::new(Vec::new());

  /// The largest value in a chunk of 1000 or fewer, on the current thread.
  pub fn scan(chunk: &[i64]) -> Option<i64> {
      SCANNED.lock().unwrap().push(chunk.len());
      chunk.iter().copied().max()
  }
  RS
    cat > /home/learner/lab/maxsplit/src/lib.rs <<'RS'
  pub mod scan;

  /// The largest of `values`, or None when there are none.
  pub fn largest(values: &[i64]) -> Option<i64> {
      scan::scan(values)
  }
  RS
    cat > /home/learner/lab/maxsplit/src/main.rs <<'RS'
  use maxsplit::{largest, scan};

  fn main() {
      // every number from 0 to 999999, in a scrambled order
      let values: Vec<i64> = (0..1_000_000i64).map(|i| i * 7919 % 1_000_000).collect();
      println!("largest of a million: {:?}", largest(&values));
      println!("largest of none: {:?}", largest(&[]));
      println!("chunks scanned: {}", scan::SCANNED.lock().unwrap().len());
  }
  RS
  fi
checks:
  - name: cargo run finds the largest, in 1025 chunks
    run: |
      cd /home/learner/lab/maxsplit || exit 1
      cargo run -q 2>/var/cache/sy-grade/maxsplit.err || grep -m 1 -E '^error' /var/cache/sy-grade/maxsplit.err
    expect: |
      largest of a million: Some(999999)
      largest of none: None
      chunks scanned: 1025
    timeout: 300
  - name: 8000 values make eight chunks of 1000, and small slices work
    run: |
      # a test of the learner's library, with other lengths
      d=/var/cache/sy-grade/maxsplit
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/maxsplit/src /home/learner/lab/maxsplit/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/chunks.rs <<'RS'
      use maxsplit::{largest, scan};

      #[test]
      fn chunks() {
          let values: Vec<i64> = (0..8000i64).map(|i| i * 7919 % 8000 - 4000).collect();
          assert_eq!(largest(&values), Some(3999));
          let mut lengths = scan::SCANNED.lock().unwrap().clone();
          lengths.sort();
          assert_eq!(lengths, vec![1000; 8]);
          assert_eq!(largest(&[]), None);
          assert_eq!(largest(&[-5]), Some(-5));
          assert_eq!(largest(&[-3; 1001]), Some(-3));
      }
      RS
      if cargo test -q --test chunks >/dev/null 2>&1; then echo "8000 values: eight chunks of 1000"; else echo "a length fails, or the chunks are wrong"; fi
    expect: "8000 values: eight chunks of 1000"
    timeout: 300
  - name: largest calls rayon::join
    run: |
      if grep -q -E '(^|[^.a-z_])join\(' /home/learner/lab/maxsplit/src/lib.rs; then echo "join: yes"; else echo "join: no"; fi
    expect: "join: yes"
    timeout: 30
solution: |
  cd /home/learner/lab/maxsplit
  cat > src/lib.rs <<'RS'
  pub mod scan;

  /// The largest of `values`, or None when there are none.
  pub fn largest(values: &[i64]) -> Option<i64> {
      if values.len() <= 1000 {
          return scan::scan(values);
      }
      let (left, right) = values.split_at(values.len() / 2);
      let (a, b) = rayon::join(|| largest(left), || largest(right));
      a.max(b)
  }
  RS
  cargo run
```

```task
id: pool-of-two
title: A pool of its own
goal: |
  `~/lab/sized_pool` squares the numbers from 0 to 99 on rayon's global pool, and adds them up. `step`, in `src/lib.rs`, does one number, and says on stderr which thread did it, by name. Don't change it. Rayon is already a dependency.

  Change `main` so that the work runs on a pool of its own, built with `rayon::ThreadPoolBuilder`: two threads, named `pool-0` and `pool-1`. `main` prints the pool's number of threads, then the sum. `cargo run` prints:

  ```
  threads in the pool: 2
  sum of squares: 328350
  ```
hints:
  - "`ThreadPoolBuilder::new().num_threads(2).thread_name(|i| format!(\"pool-{i}\")).build()` returns a `Result<ThreadPool, _>`."
  - "`pool.install(|| ...)` runs the closure in the pool, and the parallel iterators inside it use that pool."
folder: /home/learner/lab/sized_pool
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/sized_pool/Cargo.toml ]; then
    pkg /home/learner/lab/sized_pool
    echo 'rayon = "1.12.0"' >> /home/learner/lab/sized_pool/Cargo.toml
    cat > /home/learner/lab/sized_pool/src/lib.rs <<'RS'
  use std::thread;
  use std::time::Duration;

  /// `n` squared, after a millisecond of work. Says on stderr which thread did it.
  pub fn step(n: u64) -> u64 {
      eprintln!("step on {}", thread::current().name().unwrap_or("an unnamed thread"));
      thread::sleep(Duration::from_millis(1));
      n * n
  }
  RS
    cat > /home/learner/lab/sized_pool/src/main.rs <<'RS'
  use rayon::prelude::*;

  fn main() {
      let sum: u64 = (0..100u64).into_par_iter().map(sized_pool::step).sum();
      println!("sum of squares: {sum}");
  }
  RS
  fi
checks:
  - name: cargo run prints the pool's size and the sum
    run: |
      cd /home/learner/lab/sized_pool || exit 1
      cargo run -q 2>/var/cache/sy-grade/sized_pool.err || grep -m 1 -E '^error' /var/cache/sy-grade/sized_pool.err
    expect: |
      threads in the pool: 2
      sum of squares: 328350
    timeout: 300
  - name: Every step runs on pool-0 or pool-1
    run: |
      cd /home/learner/lab/sized_pool || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      steps=$(./target/debug/sized_pool 2>&1 >/dev/null | grep '^step on')
      echo "steps: $(printf '%s\n' "$steps" | grep -c .)"
      echo "steps off the pool: $(printf '%s\n' "$steps" | grep -c -v -E '^step on pool-[01]$')"
    expect: |
      steps: 100
      steps off the pool: 0
    timeout: 300
  - name: lib.rs is as it was
    run: |
      grep -c -F 'eprintln!("step on {}", thread::current().name().unwrap_or("an unnamed thread"));' /home/learner/lab/sized_pool/src/lib.rs
    expect: "1"
    timeout: 30
solution: |
  cd /home/learner/lab/sized_pool
  cat > src/main.rs <<'RS'
  use rayon::prelude::*;

  fn main() {
      let pool = rayon::ThreadPoolBuilder::new()
          .num_threads(2)
          .thread_name(|i| format!("pool-{i}"))
          .build()
          .unwrap();
      println!("threads in the pool: {}", pool.current_num_threads());
      let sum: u64 = pool.install(|| (0..100u64).into_par_iter().map(sized_pool::step).sum());
      println!("sum of squares: {sum}");
  }
  RS
  cargo run
```
