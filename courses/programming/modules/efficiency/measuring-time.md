---
id: measuring-time
title: Measuring time
summary: Counting steps predicts how work grows; a clock tells you how long it really takes. This lesson times code with Instant, shows why the numbers only mean something in a release build, why they change from run to run, and how the compiler can make a timing lie, then uses a doubling experiment to see Big-O on a real clock.
minutes: 40
objectives:
  - Time a piece of code with Instant::now and elapsed, and print the Duration it gives
  - Explain why timings are taken in a release build, and why one run is never enough
  - Spot a timing the compiler has emptied, because the answer was thrown away or replaced by a formula, and keep the work with black_box
  - Run a doubling experiment and read the growth rate from the ratio of the times
sources:
  - title: The standard library, Instant
    url: https://doc.rust-lang.org/std/time/struct.Instant.html
  - title: The standard library, Duration
    url: https://doc.rust-lang.org/std/time/struct.Duration.html
  - title: The standard library, std::hint::black_box
    url: https://doc.rust-lang.org/std/hint/fn.black_box.html
  - title: The Cargo Book, Profiles
    url: https://doc.rust-lang.org/cargo/reference/profiles.html
resources:
  - title: The Rust Performance Book, Benchmarking
    url: https://nnethercote.github.io/perf-book/benchmarking.html
    kind: book
    note: How experienced Rust programmers measure, and the tools they use once a stopwatch in the code is not enough.
  - title: The Rust Programming Language, Comparing Performance, Loops vs. Iterators
    url: https://doc.rust-lang.org/book/ch13-04-performance.html
    kind: book
    note: A measurement from the Book showing that a loop and an iterator chain take the same time in a release build.
---

## Does the prediction hold?

The last lesson predicted that an O(n²) check of every pair slows down four times when the list doubles. Is that true
on a real computer, with its memory, its other programs and its clever compiler? The only way to know is to measure:
start a clock, do the work, stop the clock. Measuring is easy to do and easy to do wrong, and this lesson is about
both.

## A stopwatch in Rust

Rust's standard library has a clock in `std::time`. `Instant::now()` reads it and gives you an **instant**, a moment
in time. Later, `elapsed()` on that instant gives you how long ago it was, as a **Duration**, a length of time:

```rust
use std::time::Instant;

// adds up every reading
fn total(readings: &[u64]) -> u64 {
    let mut sum = 0;
    for r in readings {
        sum += r;
    }
    sum
}

fn main() {
    // ten million readings, 0 to 9,999,999
    let readings: Vec<u64> = (0..10_000_000).collect();

    let start = Instant::now();
    let sum = total(&readings);
    let took = start.elapsed();

    println!("total {sum} in {took:?}");
}
```

```console
$ cargo run
   Compiling sum_timer v0.1.0 (/home/learner/lab/efficiency/sum_timer)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.15s
     Running `target/debug/sum_timer`
total 49999995000000 in 49.22999ms
```

- `use std::time::Instant;` brings in the name `Instant`, as `use` brought in `HashMap` in [[maps-and-sets]].
- The clock starts **after** the list is made, so that making the list is not timed, and stops right after `total`
  returns, before anything is printed. Only the work between `now()` and `elapsed()` is measured.
- `{took:?}` prints a `Duration` with its unit: `ns` for nanoseconds (billionths of a second), `µs` for microseconds
  (millionths), `ms` for milliseconds (thousandths) and `s` for seconds. 49.22999ms is about a twentieth of a second.
- `took.as_secs_f64()` gives the same length as a number of seconds in an `f64`, for arithmetic, and `as_millis()` a
  whole number of milliseconds.

Your numbers will not be these. They depend on the computer, and on what else it is doing, which is the first thing to
learn about timing.

## Time a release build

That run used `cargo run`, which builds the **dev profile**: Cargo's word for the settings of a debug build, which
compiles quickly and keeps the program easy to debug, but does not try to make it fast. You met the other one in
[[expressions-and-operators]]: `cargo run --release` builds the **release profile**, which is **optimized**, meaning
the compiler spends longer rewriting the program to run fast. The first line Cargo prints after compiling says which
one you got:

```console
$ cargo run --release
   Compiling sum_timer v0.1.0 (/home/learner/lab/efficiency/sum_timer)
    Finished `release` profile [optimized] target(s) in 0.10s
     Running `target/release/sum_timer`
total 49999995000000 in 3.208364ms
```

The same sum, fifteen times faster. A debug build can be 10 to 100 times slower than a release build, and not by the
same amount for every part of a program, so timing a debug build tells you very little about the program people will
run. **Always time a release build.**

## One run is not enough

Here is the same sum timed seven times in a row, in a release build:

```rust
use std::time::Instant;

// adds up every reading
fn total(readings: &[u64]) -> u64 {
    let mut sum = 0;
    for r in readings {
        sum += r;
    }
    sum
}

fn main() {
    let readings: Vec<u64> = (0..10_000_000).collect();

    for run in 1..=7 {
        let start = Instant::now();
        let sum = total(&readings);
        let took = start.elapsed();
        println!("run {run}: total {sum} in {took:?}");
    }
}
```

```console
$ cargo run --release
   Compiling runs v0.1.0 (/home/learner/lab/efficiency/runs)
    Finished `release` profile [optimized] target(s) in 0.10s
     Running `target/release/runs`
run 1: total 49999995000000 in 3.285216ms
run 2: total 49999995000000 in 2.630907ms
run 3: total 49999995000000 in 2.923973ms
run 4: total 49999995000000 in 2.730542ms
run 5: total 49999995000000 in 2.7077ms
run 6: total 49999995000000 in 2.435492ms
run 7: total 49999995000000 in 2.720664ms
```

The same work, the same answer, and seven different times. The computer is running other programs, and the processor
changes its speed to save power. The first run is often the slowest: the processor may still be speeding up, and its
**cache**, a small, very fast memory of its own where it keeps the data and instructions it used recently, does not
yet hold what this loop needs.

So time the work several times and report one number that sums them up. The **median**, the middle time once the
times are sorted, is a good choice: one slow run, when something else happened to be busy, does not move it. The
fastest time is another honest choice, since nothing makes code run faster than it can. A single run is a guess. The
second task of this lesson writes the median.

## When the compiler is cleverer than you

An optimizing compiler is allowed to change your program in any way that does not change what it prints. Sometimes
that changes what you are timing. This program times a loop that adds up 0, 1, 2 and so on up to n, for three sizes:

```rust
use std::time::Instant;

// adds up 0, 1, 2 and so on, up to but not including n
fn count_up(n: u64) -> u64 {
    let mut sum = 0;
    for k in 0..n {
        sum += k;
    }
    sum
}

fn main() {
    for n in [1_000_000, 10_000_000, 100_000_000] {
        let start = Instant::now();
        let sum = count_up(n);
        let took = start.elapsed();
        println!("n = {n:>9}: total {sum} in {took:?}");
    }
}
```

```console
$ cargo run
   Compiling count_up v0.1.0 (/home/learner/lab/efficiency/count_up)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.10s
     Running `target/debug/count_up`
n =   1000000: total 499999500000 in 7.010064ms
n =  10000000: total 49999995000000 in 67.313736ms
n = 100000000: total 4999999950000000 in 612.165566ms
$ cargo run --release
   Compiling count_up v0.1.0 (/home/learner/lab/efficiency/count_up)
    Finished `release` profile [optimized] target(s) in 0.04s
     Running `target/release/count_up`
n =   1000000: total 499999500000 in 120ns
n =  10000000: total 49999995000000 in 50ns
n = 100000000: total 4999999950000000 in 50ns
```

The debug build grows ten times with n, as an O(n) loop should. The release build takes 50 nanoseconds whatever n is.
The compiler recognized the loop and replaced it with the formula n × (n - 1) / 2, the very trick of the lesson Big-O.
Your program got faster, but you did not measure the loop at all.

The other way to fool yourself is to throw the answer away. If nothing uses a result, the compiler may skip the work
that makes it. `std::hint::black_box` stops that: it is a function that hands back whatever you give it, and tells
the compiler to assume anything at all could happen to it, so the work has to be done for real:

```rust
use std::hint::black_box;
use std::time::Instant;

// adds up every reading
fn total(readings: &[u64]) -> u64 {
    let mut sum = 0;
    for r in readings {
        sum += r;
    }
    sum
}

fn main() {
    let readings: Vec<u64> = (0..10_000_000).collect();

    let start = Instant::now();
    total(&readings);
    println!("answer thrown away: {:?}", start.elapsed());

    let start = Instant::now();
    black_box(total(black_box(&readings)));
    println!("answer kept:        {:?}", start.elapsed());
}
```

```console
$ cargo run --release
   Compiling thrown_away v0.1.0 (/home/learner/lab/efficiency/thrown_away)
    Finished `release` profile [optimized] target(s) in 0.10s
     Running `target/release/thrown_away`
answer thrown away: 191ns
answer kept:        3.045971ms
```

- `total(&readings);` alone, with its answer unused: 191 nanoseconds, far too little to add up ten million numbers.
  The compiler saw that nobody looks at the answer and left the work out.
- `black_box(&readings)` hides the readings from the compiler, so it cannot work the answer out in advance, and
  `black_box(total(...))` makes it act as if the answer is used. Now the time is real.

When a timing is suspiciously small, or does not grow with n, suspect the compiler. Using the answer, by printing it
as the earlier programs did, also works.

## Seeing Big-O on a clock

A **doubling experiment** times the same work for n, 2n, 4n and so on, and divides each time by the one before. The
ratio tells you the growth rate: about 1 for O(1), about 2 for O(n), a little over 2 for O(n log n), and about 4 for
O(n²). Here is the all-pairs check of the lesson Counting steps, on lists with no repeats:

```rust
use std::time::Instant;

// whether two runners got the same bib number, comparing every pair
fn has_repeat(bibs: &[u32]) -> bool {
    for i in 0..bibs.len() {
        for j in i + 1..bibs.len() {
            if bibs[i] == bibs[j] {
                return true;
            }
        }
    }
    false
}

fn main() {
    let mut before = 0.0;
    for n in [5_000, 10_000, 20_000, 40_000] {
        // every bib different, the worst case
        let bibs: Vec<u32> = (0..n).collect();

        let start = Instant::now();
        let found = has_repeat(&bibs);
        let seconds = start.elapsed().as_secs_f64();

        if before > 0.0 {
            println!("n = {n:>6}: {found} in {seconds:.4} s, {:.1} times as long", seconds / before);
        } else {
            println!("n = {n:>6}: {found} in {seconds:.4} s");
        }
        before = seconds;
    }
}
```

```console
$ cargo run --release
   Compiling doubling v0.1.0 (/home/learner/lab/efficiency/doubling)
    Finished `release` profile [optimized] target(s) in 0.12s
     Running `target/release/doubling`
n =   5000: false in 0.0062 s
n =  10000: false in 0.0222 s, 3.6 times as long
n =  20000: false in 0.0899 s, 4.1 times as long
n =  40000: false in 0.3659 s, 4.1 times as long
```

- `found` is printed, so the compiler cannot skip the work.
- `as_secs_f64()` turns each `Duration` into seconds, so that one time can be divided by another.
- `before` keeps the previous time; on the first row there is none, so no ratio is printed.

The ratios are close to 4: the prediction holds on a real clock. Here is the same experiment on the O(n) `total` of
the first program, with bigger lists so that each time is long enough to read:

```rust
use std::time::Instant;

// adds up every reading
fn total(readings: &[u64]) -> u64 {
    let mut sum = 0;
    for r in readings {
        sum += r;
    }
    sum
}

fn main() {
    let mut before = 0.0;
    for n in [10_000_000, 20_000_000, 40_000_000] {
        let readings: Vec<u64> = (0..n).collect();

        let start = Instant::now();
        let sum = total(&readings);
        let seconds = start.elapsed().as_secs_f64();

        if before > 0.0 {
            println!("n = {n:>8}: {sum} in {seconds:.4} s, {:.1} times as long", seconds / before);
        } else {
            println!("n = {n:>8}: {sum} in {seconds:.4} s");
        }
        before = seconds;
    }
}
```

It prints `sum` where the other printed `found`, so the work is used. Run twice:

```console
$ cargo run --release
   Compiling doubling_sum v0.1.0 (/home/learner/lab/efficiency/doubling_sum)
    Finished `release` profile [optimized] target(s) in 0.08s
     Running `target/release/doubling_sum`
n = 10000000: 49999995000000 in 0.0022 s
n = 20000000: 199999990000000 in 0.0044 s, 2.0 times as long
n = 40000000: 799999980000000 in 0.0080 s, 1.8 times as long
$ cargo run --release -q
n = 10000000: 49999995000000 in 0.0037 s
n = 20000000: 199999990000000 in 0.0054 s, 1.5 times as long
n = 40000000: 799999980000000 in 0.0091 s, 1.7 times as long
```

Around 2, as O(n) predicts, but look how much the second run differs from the first. These times are a few
milliseconds, and at that size the noise of the computer is a big part of each one. Bigger inputs and several runs
give steadier ratios.

## Honest numbers

1. Time a release build.
2. Start the clock right before the work and stop it right after: not the setup, not the printing.
3. Use the answer, or pass it to `black_box`, so the compiler cannot leave the work out.
4. Time it several times and report the median or the fastest, never a single run.
5. Prefer work that takes at least a few milliseconds; shorter times are mostly noise.
6. Compare times on the same computer, and read growth from ratios, not from one number.

## Check yourself

Read each program and work out what it prints before you pick an answer. Each one has `use std::time::Duration;` at
the top. `Duration::from_micros`, `from_millis` and `from_secs` make a `Duration` of that many microseconds,
milliseconds or seconds.

```rust
let took = Duration::from_micros(2_500);
println!("{took:?} {} {}", took.as_millis(), took.as_secs_f64());
```

```quiz
id: predict-duration
question: What does the program above print?
options:
  - text: "`2.5ms 2 0.0025`"
    correct: true
  - text: "`2500µs 2.5 0.0025`"
    why: "`{:?}` picks the largest unit that keeps a whole number in front of the point, and `as_millis()` is a whole number of milliseconds."
  - text: "`2.5ms 3 0.0025`"
    why: "`as_millis()` drops the part of a millisecond that is left over, as whole-number division does. It does not round."
explain: "2,500 microseconds is 2.5 milliseconds. `as_millis()` keeps the whole milliseconds, 2, and `as_secs_f64()` gives 0.0025 seconds."
```

```rust
let mut runs = vec![
    Duration::from_millis(9),
    Duration::from_millis(4),
    Duration::from_millis(5),
    Duration::from_millis(31),
    Duration::from_millis(5),
];
runs.sort();
println!("{:?} {:?} {:?}", runs[0], runs[runs.len() / 2], runs[runs.len() - 1]);
```

```quiz
id: predict-median
question: What does the program above print?
options:
  - text: "`4ms 5ms 31ms`"
    correct: true
  - text: "`9ms 5ms 5ms`"
    why: "The list is sorted first, so it is 4, 5, 5, 9, 31: the fastest, the middle one, and the slowest."
  - text: "`4ms 10.8ms 31ms`"
    why: "10.8 ms is the average. `runs[runs.len() / 2]` is the middle one of the sorted list, the median."
explain: "Sorted, the runs are 4, 5, 5, 9 and 31 ms. The middle one, at position 2, is 5 ms. The slow 31 ms run pulls the average up to 10.8 ms but does not move the median."
```

```rust
let before = Duration::from_millis(40);
let after = Duration::from_millis(160);
println!("{:.1}", after.as_secs_f64() / before.as_secs_f64());
```

```quiz
id: predict-ratio
question: "These are the times of a doubling experiment, for n and then 2n. What does the program print, and what growth rate does it suggest?"
options:
  - text: "`4.0`, which suggests O(n²)"
    correct: true
  - text: "`4.0`, which suggests O(n)"
    why: "An O(n) function given twice the work takes about twice as long, a ratio of 2."
  - text: "`120.0`, which suggests O(n²)"
    why: "The program divides the times, 0.16 / 0.04, rather than subtracting them."
explain: "Doubling n made it four times slower, which is what O(n²) predicts."
```

```quiz
id: tiny-time
question: "In a release build, a timed loop over 100 million numbers takes 50ns, and the same loop over 1 million also takes 50ns. What is the most likely reason?"
options:
  - text: The compiler replaced the loop, or left it out, so the work was not timed
    correct: true
  - text: The computer is fast enough to add 100 million numbers in 50 nanoseconds
    why: "At about a billion simple steps a second, 100 million additions take around a tenth of a second."
  - text: "`Instant` cannot measure anything shorter than a second"
    why: "It measures nanoseconds, as the 50ns shows. The work just was not there to measure."
explain: "A time that does not grow with n, or is far too small for the work, means the compiler changed what you timed. Use the answer, or `black_box`."
```

```quiz
id: why-release
question: Why do you time a release build rather than a debug build?
options:
  - text: The release build is the optimized program people will run, and a debug build can be many times slower, unevenly
    correct: true
  - text: "`Instant` only works in a release build"
    why: The clock works in both; the debug timings at the top of the lesson were real.
  - text: A release build always takes the same time on every run
    why: "Release runs vary too, which is why you time several of them."
explain: "`cargo run --release` builds the release profile. Cargo's `Finished` line says which profile you got."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/efficiency`, if they are not
there: `stopwatch` and `median_time`.

```task
id: time-only-the-work
title: Time only the work
goal: |
  `~/lab/efficiency/stopwatch` should time how long `total` takes to add up two million readings, but its clock starts
  before the readings are made and stops after the total is printed, so it also times making the list and printing.
  Move the start and the stop so that only the call to `total` is timed: start the clock after the list is made, and
  keep `start.elapsed()` in a variable on the line after the call, before anything is printed. It must still print
  `total: 1999999000000` and then `took: ` and the time, with no warnings.
hints:
  - "Move `let start = Instant::now();` to the line after `let readings ...`, right before `let sum = total(&readings);`."
  - "Then add `let took = start.elapsed();` right after the sum, and print `took` with `{took:?}`."
folder: /home/learner/lab/efficiency/stopwatch
setup: |
  @include shared/timing.sh
checks:
  - name: The program prints the total and a time
    run: sy-run /home/learner/lab/efficiency/stopwatch
    match: 'total: 1999999000000\ntook: [0-9.]+(ns|µs|ms|s)'
  - name: The clock starts after the list is made and stops before anything is printed
    run: |
      awk '/collect\(\)/ && !b {b=NR} /Instant::now\(\)/ && !s {s=NR} /total\(&readings\)/ && !t {t=NR} /elapsed\(\)/ && !e {e=NR} /println!/ && !p {p=NR} END {if (b && s && t && e && p && b < s && s < t && t < e && e < p) print "only the sum is timed"; else print "the clock times more than the sum"}' /home/learner/lab/efficiency/stopwatch/src/main.rs
    expect: only the sum is timed
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/efficiency/stopwatch
    expect: no warnings
solution: |
  cd /home/learner/lab/efficiency/stopwatch
  cat > src/main.rs <<'RS'
  use std::time::Instant;

  // adds up every reading
  fn total(readings: &[u64]) -> u64 {
      let mut sum = 0;
      for r in readings {
          sum += r;
      }
      sum
  }

  fn main() {
      // two million readings, 0 to 1,999,999
      let readings: Vec<u64> = (0..2_000_000).collect();

      let start = Instant::now();
      let sum = total(&readings);
      let took = start.elapsed();

      println!("total: {sum}");
      println!("took: {took:?}");
  }
  RS
  cargo run --release
```

```task
id: median-of-runs
title: The median and the spread of some runs
goal: |
  `~/lab/efficiency/median_time` is a library project for summing up timings. Replace both `todo!(...)`s:

  - `median(runs)` returns the middle `Duration` once the runs are sorted: for 9, 4, 5, 31 and 5 ms it is 5 ms. For
    an even number of runs it is halfway between the two in the middle: for 8, 2, 6 and 4 ms it is 5 ms. With no runs
    it returns `Duration::ZERO`.
  - `spread(runs)` returns the slowest run minus the fastest: 27 ms for 9, 4, 5, 31 and 5 ms. With no runs, or one,
    it returns `Duration::ZERO`.

  `runs` is borrowed, so sort a copy of it, not the runs themselves.
hints:
  - "`let mut sorted = runs.to_vec();` makes a `Vec` you own, and `sorted.sort();` sorts it: a `Duration` can be compared with `<` like a number."
  - "With `n = sorted.len()`, the middle of an odd number is `sorted[n / 2]`. For an even number, the two in the middle are at `n / 2 - 1` and `n / 2`, and `(a + b) / 2` works on `Duration`s."
  - "For the spread, after sorting, the fastest is first and the slowest is last: `sorted[n - 1] - sorted[0]`."
folder: /home/learner/lab/efficiency/median_time
setup: |
  @include shared/timing.sh
checks:
  - name: median gives the middle run, or halfway between the two middle ones
    run: |
      sy-test /home/learner/lab/efficiency/median_time <<'RS'
      use median_time::median;
      use std::time::Duration;
      fn ms(list: &[u64]) -> Vec<Duration> {
          let mut v = Vec::new();
          for m in list {
              v.push(Duration::from_millis(*m));
          }
          v
      }
      #[test]
      fn middle() {
          assert_eq!(median(&ms(&[9, 4, 5, 31, 5])), Duration::from_millis(5));
          assert_eq!(median(&ms(&[7])), Duration::from_millis(7));
          assert_eq!(median(&ms(&[3, 1, 2])), Duration::from_millis(2));
      }
      #[test]
      fn even() {
          assert_eq!(median(&ms(&[8, 2, 6, 4])), Duration::from_millis(5));
          assert_eq!(median(&ms(&[4, 10])), Duration::from_millis(7));
          assert_eq!(median(&ms(&[1, 2])), Duration::from_micros(1500));
      }
      #[test]
      fn none() {
          assert_eq!(median(&[]), Duration::ZERO);
      }
      RS
    expect: ok
  - name: spread gives the slowest minus the fastest
    run: |
      sy-test /home/learner/lab/efficiency/median_time <<'RS'
      use median_time::spread;
      use std::time::Duration;
      #[test]
      fn spreads() {
          let runs = [Duration::from_millis(9), Duration::from_millis(4), Duration::from_millis(5), Duration::from_millis(31), Duration::from_millis(5)];
          assert_eq!(spread(&runs), Duration::from_millis(27));
          assert_eq!(spread(&[Duration::from_millis(3)]), Duration::ZERO);
          assert_eq!(spread(&[]), Duration::ZERO);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/efficiency/median_time
    expect: no warnings
solution: |
  cd /home/learner/lab/efficiency/median_time
  cat > src/lib.rs <<'RS'
  use std::time::Duration;

  // The middle time of a set of runs: the one in the middle once they are sorted, or, for an
  // even number of runs, halfway between the two in the middle. Duration::ZERO when there are none.
  pub fn median(runs: &[Duration]) -> Duration {
      if runs.is_empty() {
          return Duration::ZERO;
      }
      let mut sorted = runs.to_vec();
      sorted.sort();
      let n = sorted.len();
      if n % 2 == 1 {
          sorted[n / 2]
      } else {
          (sorted[n / 2 - 1] + sorted[n / 2]) / 2
      }
  }

  // How far apart the fastest and the slowest runs are: the slowest minus the fastest, or
  // Duration::ZERO when there are none.
  pub fn spread(runs: &[Duration]) -> Duration {
      if runs.is_empty() {
          return Duration::ZERO;
      }
      let mut sorted = runs.to_vec();
      sorted.sort();
      sorted[sorted.len() - 1] - sorted[0]
  }
  RS
```

```mistakes
- **Forgetting the `use` line.** `Instant::now()` without `use std::time::Instant;` gives
  ``error[E0433]: cannot find type `Instant` in this scope``, and rustc's help shows the line to add:
  `use std::time::Instant;`.
- **Printing a `Duration` with `{}`.** ``error[E0277]: `Duration` doesn't implement `std::fmt::Display` ``, with the
  note ``in format strings you may be able to use `{:?}` (or `{:#?}` for pretty-print) instead``. A `Duration` has
  no one way to be written for people, so it only has the `{:?}` form, which picks a unit for you.
- **Timing a debug build.** `cargo run` builds the dev profile, and its times can be ten times the real ones or more.
  Use `cargo run --release`, and check that Cargo says `release` profile.
- **Timing the setup or the printing.** A clock started before the input is made, or stopped after a `println!`,
  measures those too. Put `Instant::now()` right before the work and `elapsed()` right after.
- **A time that is too good to be true.** 50ns for a hundred million additions means the compiler changed the work.
  Use the answer, or wrap the input and the answer in `black_box`.
```

## Words from this lesson

- **Instant**: a moment read from the computer's clock with `Instant::now()`.
- **Duration**: a length of time, such as the one `elapsed()` gives; it prints with a unit: ns, µs, ms or s.
- **dev profile**: Cargo's settings for a debug build, made by `cargo run`; quick to compile, slow to run.
- **release profile**: Cargo's settings for an optimized build, made by `cargo run --release`.
- **optimized**: rewritten by the compiler to run faster without changing what the program prints.
- **cache**: a small, very fast memory inside the processor for the data it used recently.
- **median**: the middle value once a list of values is sorted; a slow run does not move it.
- **black_box**: `std::hint::black_box`, a function that hands back its argument and stops the compiler from
  leaving out the work that makes it.
- **doubling experiment**: timing the work for n, 2n, 4n and so on, and reading the growth rate from the ratios.
