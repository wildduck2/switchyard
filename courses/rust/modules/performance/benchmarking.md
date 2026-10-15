---
id: benchmarking
title: "Benchmarking"
summary: "A change is faster only when a measurement says so. This lesson benchmarks two ways to count primes with criterion: a `[[bench]]` target without the standard harness, `criterion_group!` and `criterion_main!`, a report read line by line, a second run that compares itself with the first, `std::hint::black_box` keeping the optimizer from computing the answer at compile time, a benchmark group that compares both functions over three inputs, and the options that filter, save baselines and check benchmarks in CI."
minutes: 40
objectives:
  - "Explain what a benchmark measures, why wall time varies from run to run, and why a measurement comes before an optimization"
  - "Add criterion as a dev-dependency, declare a `[[bench]]` target with `harness = false`, and write a benchmark with `bench_function`, `criterion_group!` and `criterion_main!`"
  - "Read criterion's report: the time's confidence interval, outliers, the change against the last run, and the slope, mean and median lines"
  - "Keep the optimizer from precomputing or deleting the measured work with `std::hint::black_box`, and spot a benchmark that measured nothing"
  - "Compare functions over several inputs with a benchmark group and `BenchmarkId`, filter benchmarks, save and compare baselines, and check benchmarks in CI without measuring"
sources:
  - title: "The Rust Performance Book: Benchmarking"
    url: https://nnethercote.github.io/perf-book/benchmarking.html
  - title: "Criterion.rs: Getting Started"
    url: https://bheisler.github.io/criterion.rs/book/getting_started.html
  - title: "Criterion.rs: Command-Line Output"
    url: https://bheisler.github.io/criterion.rs/book/user_guide/command_line_output.html
  - title: "Criterion.rs: Command-Line Options"
    url: https://bheisler.github.io/criterion.rs/book/user_guide/command_line_options.html
  - title: "Criterion.rs: Comparing Functions"
    url: https://bheisler.github.io/criterion.rs/book/user_guide/comparing_functions.html
  - title: "Function std::hint::black_box"
    url: https://doc.rust-lang.org/std/hint/fn.black_box.html
  - title: "The Cargo Book: cargo bench"
    url: https://doc.rust-lang.org/cargo/commands/cargo-bench.html
resources:
  - title: "Criterion.rs: Timing Loops"
    url: https://bheisler.github.io/criterion.rs/book/user_guide/timing_loops.html
    kind: reference
    note: "`iter`, `iter_batched` and the rest: which loop to use when each iteration needs fresh input, such as a sort that would otherwise sort already sorted data."
  - title: "hyperfine"
    url: https://github.com/sharkdp/hyperfine
    kind: tool
    note: "Times whole commands rather than functions, with warmup runs and statistics, for comparing two builds of a program from the outside."
---
## Measure first

This module is about making programs faster, and it starts with how to tell whether they are. A change that ought to speed code up can leave it as it was, or slow it down, and the only way to know is to run both versions and compare. The Rust Performance Book puts benchmarking first for that reason: comparing two versions of one program "lets us reliably answer the question “did this change speed things up?”"

What to measure depends on the program. The Performance Book: "Wall-time is an obvious choice in many cases because it corresponds to what users perceive. However, it can suffer from high variance." Wall time is the time on a clock, from start to end, and it changes from run to run: other processes share the CPU, caches start cold or warm, and the CPU changes its own clock speed. One timing says little. Many timings and some statistics say more, and that is what a benchmarking library adds.

The Performance Book lists the options. The standard library's own `#[bench]` functions "use unstable features and therefore only work on nightly Rust." Criterion is a library that works on stable Rust, runs a function many times, and reports a confidence interval rather than a single number. Hyperfine times whole programs from the outside. This lesson uses criterion, and its advice holds for all of them: "Mediocre benchmarking is far better than no benchmarking."

## Two ways to count primes

The code to measure is a library, `~/lab/primes`, with two functions that count the primes below a number:

```console runnable
$ cargo new --lib primes
    Creating library `primes` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/lib.rs
//! Two ways to count the primes below a number.

/// Whether `k` is prime: no number from 2 up to its square root divides it.
pub fn is_prime(k: u32) -> bool {
    k >= 2 && (2..).take_while(|d| d * d <= k).all(|d| k % d != 0)
}

/// How many primes are below `n`, testing each number with [`is_prime`].
pub fn count_trial(n: u32) -> usize {
    (2..n).filter(|&k| is_prime(k)).count()
}

/// How many primes are below `n`, with the sieve of Eratosthenes: each prime
/// crosses out its multiples, and the numbers never crossed out are prime.
pub fn count_sieve(n: u32) -> usize {
    let n = n as usize;
    let mut composite = vec![false; n];
    let mut count = 0;
    for i in 2..n {
        if !composite[i] {
            count += 1;
            for j in (i * i..n).step_by(i) {
                composite[j] = true;
            }
        }
    }
    count
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn both_count_the_same() {
        for n in [0, 1, 2, 3, 10, 100, 1000, 10_000] {
            assert_eq!(count_trial(n), count_sieve(n), "below {n}");
        }
        assert_eq!(count_sieve(100), 25);
    }
}
$ cargo test -q 2>&1 | grep 'test result'
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `cargo new --lib primes` makes a library package. Benchmarks call a library's public functions, as the next section shows.
- `is_prime(k)` is trial division. A number `k` is prime when no number from 2 up to its square root divides it: if `k` had a divisor larger than its square root, it would have a smaller one too.
  - `(2..)` counts up from 2 without end. `take_while(|d| d * d <= k)` stops at the square root, without computing one. `all(|d| k % d != 0)` is true when no `d` divides `k`, and stops at the first one that does.
  - `k >= 2 &&` comes first because 0 and 1 aren't prime. For them, the range would end at once and `all` would be `true`.
- `count_trial(n)` tests every number from 2 to `n - 1` with `is_prime`, and counts the ones that pass.
- `count_sieve(n)` is the sieve of Eratosthenes. It keeps one `bool` per number, `composite`, all `false` at the start.
  - It walks from 2 up. A number nobody has crossed out is prime, so it's counted, and then its multiples are crossed out: `(i * i..n).step_by(i)` is `i * i`, `i * i + i`, `i * i + 2 * i` and on, up to `n`. Smaller multiples, such as `2 * i`, were already crossed out by a smaller prime.
  - It does no division at all. It trades memory, one byte per number, for time.
- `both_count_the_same` checks the two against each other for eight values of `n`, and checks one against a known answer: there are 25 primes below 100. A benchmark of a wrong function is worth nothing, so the test comes first.
- `cargo test -q` prints two result lines: the unit test passed, and there are no doctests.

## criterion and cargo bench

`cargo add --dev criterion` adds criterion as a dev-dependency:

```console runnable
$ cargo add --dev criterion 2>&1 | grep -v -E '^ +Adding [a-z0-9_-]+ v[0-9.]+$'
    Updating crates.io index
      Adding criterion v0.8.2 to dev-dependencies
             Features:
             + cargo_bench_support
             + plotters
             + rayon
             - async
             - async_futures
             - async_smol
             - async_tokio
             - csv_output
             - html_reports
             - real_blackbox
             - stable
    Updating crates.io index
     Locking 74 packages to highest Rust 1.99.0 compatible versions
$ cat benches/count.rs
use std::hint::black_box;

use criterion::{Criterion, criterion_group, criterion_main};
use primes::{count_sieve, count_trial};

fn count(c: &mut Criterion) {
    c.bench_function("trial 10000", |b| b.iter(|| count_trial(black_box(10_000))));
    c.bench_function("sieve 10000", |b| b.iter(|| count_sieve(black_box(10_000))));
}

criterion_group!(benches, count);
criterion_main!(benches);
$ cargo bench 2>&1 | grep -v -E '^ +(Compiling|Locking|Adding|Downloaded|Downloading) '
    Finished `bench` profile [optimized] target(s) in 15.33s
     Running unittests src/lib.rs (target/release/deps/primes-7c5d0cb68e553e5c)

running 1 test
test tests::both_count_the_same ... ignored

test result: ok. 0 passed; 0 failed; 1 ignored; 0 measured; 0 filtered out; finished in 0.00s

     Running benches/count.rs (target/release/deps/count-721848ba62c85358)

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `--dev` puts it under `[dev-dependencies]`. Cargo builds dev-dependencies for tests, examples and benchmarks, and never for the library itself, so code that uses `primes` doesn't download criterion.
- The `Features:` list is criterion's optional features. `+` is on by default: `cargo_bench_support`, `plotters`, which draws charts without any outside program, and `rayon`. `-` is off: the `async` ones, which time async code, `csv_output`, `html_reports` and the rest.
- `Locking 74 packages`: criterion and 73 others it depends on, one `Adding` line each, which the `grep -v` hides. `Cargo.lock` lists the packages for every platform, `winapi` and `wasm-bindgen` among them, and a build compiles only the ones this platform needs. They're all for the benchmarks, and none ends up in the library.
- `benches/count.rs` is a benchmark target. Cargo treats each `.rs` file in `benches/` as a benchmark, a separate crate that links against the library. The criterion book: "Cargo compiles benchmarks (or at least, the ones in /benches) as if each one was a separate crate from the main crate. This means that we need to import our library crate as an external crate, and it means that we can only benchmark public functions." That's why `use primes::{count_sieve, count_trial};`.
- `fn count(c: &mut Criterion)`: a function that defines benchmarks. criterion passes it a `Criterion`, the object that runs them.
- `c.bench_function("trial 10000", |b| ...)` defines one benchmark. The first argument is its name, its ID. The closure gets a `Bencher`, `b`, and `b.iter(|| ...)` hands it the code to time: the closure is the work done once per iteration.
- `count_trial(black_box(10_000))`: the input goes through `std::hint::black_box`. A later section shows what happens without it.
- `criterion_group!(benches, count)` makes a group called `benches` out of the function `count`. `criterion_main!(benches)` writes a `main` function that runs the group.
- `cargo bench` builds with the `bench` profile, `[optimized]`. The Cargo book gives its default settings as `inherits = "release"`: the release profile's settings. Timing an unoptimized build measures code nobody ships.
- `Running unittests src/lib.rs`: Cargo also builds the library as a benchmark. From the Cargo book, `cargo bench` builds "lib as a benchmark" when no target is named. The library's harness looks for `#[bench]` functions, finds none, and shows the one test as `ignored`.
- `Running benches/count.rs` then prints `running 0 tests`, and nothing was measured. The benchmark was built with the standard test harness, libtest, which looks for `#[test]` and `#[bench]` functions and ignores the `main` that `criterion_main!` wrote.

The Cargo book on `cargo bench`: "The libtest harness may be disabled by setting harness = false in the target manifest settings, in which case your code will need to provide its own main function to handle running benchmarks." criterion provides that `main`, so the benchmark needs `harness = false`.

## harness = false

A `[[bench]]` table in `Cargo.toml` describes a benchmark target. The double brackets are TOML's array of tables, one table for each benchmark:

```console runnable
$ printf '\n[[bench]]\nname = "count"\nharness = false\n' >> Cargo.toml && cat Cargo.toml
[package]
name = "primes"
version = "0.1.0"
edition = "2024"

[dependencies]

[dev-dependencies]
criterion = "0.8.2"

[[bench]]
name = "count"
harness = false
$ cargo bench
   Compiling primes v0.1.0 (/home/learner/lab/primes)
    Finished `bench` profile [optimized] target(s) in 0.87s
     Running unittests src/lib.rs (target/release/deps/primes-7c5d0cb68e553e5c)

running 1 test
test tests::both_count_the_same ... ignored

test result: ok. 0 passed; 0 failed; 1 ignored; 0 measured; 0 filtered out; finished in 0.00s

     Running benches/count.rs (target/release/deps/count-721848ba62c85358)
Gnuplot not found, using plotters backend
Benchmarking trial 10000
Benchmarking trial 10000: Warming up for 3.0000 s
Benchmarking trial 10000: Collecting 100 samples in estimated 5.0012 s (61k iterations)
Benchmarking trial 10000: Analyzing
trial 10000             time:   [81.047 µs 81.310 µs 81.595 µs]
Found 3 outliers among 100 measurements (3.00%)
  2 (2.00%) high mild
  1 (1.00%) high severe

Benchmarking sieve 10000
Benchmarking sieve 10000: Warming up for 3.0000 s
Benchmarking sieve 10000: Collecting 100 samples in estimated 5.0379 s (333k iterations)
Benchmarking sieve 10000: Analyzing
sieve 10000             time:   [14.966 µs 15.024 µs 15.116 µs]
Found 7 outliers among 100 measurements (7.00%)
  5 (5.00%) high mild
  2 (2.00%) high severe
```

- `name = "count"` matches `benches/count.rs`. `harness = false` builds it without libtest, so its `main` is `criterion_main!`'s.
- `Gnuplot not found, using plotters backend`: criterion draws charts with gnuplot when it's installed, and otherwise with its own `plotters` code. The sandbox has no gnuplot. This line appears on every run.
- Each benchmark goes through four steps:
  - `Benchmarking trial 10000`: it starts.
  - `Warming up for 3.0000 s`: three seconds of running the function untimed. The criterion book: "this is to warm up the processor caches and (if applicable) file system caches." The warm-up also tells criterion roughly how long one iteration takes.
  - `Collecting 100 samples in estimated 5.0012 s (61k iterations)`: 100 samples, each one many iterations timed together, within about five seconds. 61,000 iterations of about 81 µs each fill those five seconds.
  - `Analyzing`: the statistics.
- `time: [81.047 µs 81.310 µs 81.595 µs]` is the result: how long one call to `count_trial(10_000)` takes. The criterion book: "The left and right values show the lower and upper bounds of the confidence interval respectively, while the center value shows Criterion.rs' best estimate of the time taken for each iteration of the benchmarked routine." The interval is 95%: criterion is 95% confident the true time is between 81.047 µs and 81.595 µs. It's narrow, under 1% wide, so this measurement is steady.
- `Found 3 outliers among 100 measurements (3.00%)`: samples far from the rest. `high` means slower than the others. `mild` and `severe` say how far: criterion uses Tukey's fences, ranges built from the middle half of the samples. `severe` is past the outer fence. The criterion book: "A large number of outliers suggests that the benchmark results are noisy and should be viewed with appropriate skepticism." 3 and 7 out of 100 is normal for a machine that runs other things too.
- `sieve 10000`: 15.024 µs, against 81.310 µs for trial division. The sieve is 5.4 times as fast at `n = 10_000`. Whether that holds for other values of `n` is a question for a later section.

## --verbose and [lib] bench = false

Options for criterion go after `--`, which tells Cargo to pass the rest to the benchmark program. `--verbose` prints more statistics, and a word on its own is a filter: only benchmarks whose ID matches it run.

```console runnable
$ cargo bench -- --verbose sieve
    Finished `bench` profile [optimized] target(s) in 0.01s
     Running unittests src/lib.rs (target/release/deps/primes-7c5d0cb68e553e5c)
error: Unrecognized option: 'verbose'
error: bench failed, to rerun pass `--lib`
$ printf '\n[lib]\nbench = false\n' >> Cargo.toml && tail -n 6 Cargo.toml
[[bench]]
name = "count"
harness = false

[lib]
bench = false
$ cargo bench -- --verbose sieve
   Compiling primes v0.1.0 (/home/learner/lab/primes)
    Finished `bench` profile [optimized] target(s) in 0.88s
     Running benches/count.rs (target/release/deps/count-721848ba62c85358)
Gnuplot not found, using plotters backend
Benchmarking sieve 10000
Benchmarking sieve 10000: Warming up for 3.0000 s
Benchmarking sieve 10000: Collecting 100 samples in estimated 5.0218 s (333300 iterations)
Benchmarking sieve 10000: Analyzing
sieve 10000             time:   [15.056 µs 15.092 µs 15.136 µs]
                        change: [+0.2633% +0.6723% +1.0733%] (p = 0.00 < 0.05)
                        Change within noise threshold.
Found 11 outliers among 100 measurements (11.00%)
  8 (8.00%) high mild
  3 (3.00%) high severe
slope  [15.056 µs 15.136 µs] R^2            [0.9790847 0.9786979]
mean   [15.062 µs 15.148 µs] std. dev.      [171.96 ns 263.54 ns]
median [15.018 µs 15.074 µs] med. abs. dev. [100.87 ns 174.31 ns]
```

- The first try fails: `error: Unrecognized option: 'verbose'`, from `Running unittests src/lib.rs`. Cargo passes the options to every benchmark program it runs, and that includes the library's libtest harness, which doesn't know `--verbose`. It fails, and Cargo stops before it gets to criterion. The criterion book's FAQ: "This will occur when running cargo bench with any argument that Criterion.rs supports but libtest does not. For example, --verbose and --save-baseline will cause this issue, while --help will not."
- The fix is to stop Cargo from benchmarking the library: `bench = false` in its `[lib]` table. `cargo bench --bench count -- --verbose` would also work, by naming the one benchmark to run, but it has to be typed every time.
- The second try runs only `benches/count.rs`, and the filter `sieve` picks `sieve 10000` alone.
- `(333300 iterations)`: `--verbose` prints the exact count, where the short form said `333k`.
- `change: [+0.2633% +0.6723% +1.0733%] (p = 0.00 < 0.05)`: criterion saved the first run's results, and compares this run with them. The interval is the change in time: between 0.26% and 1.07% slower, best estimate 0.67%. `p` is the probability that a difference this large happens by chance. 0.00 is below the cutoff of 0.05, so the difference is real.
- `Change within noise threshold.`: real, and too small to matter. criterion ignores a change whose interval reaches into a band around zero, the noise threshold. The criterion book: "benchmark results that overlap the range +-noise_threshold are assumed to be noise and considered insignificant." criterion 0.8.2 sets that band to 1%, as its source shows later in this lesson, and +0.26% to +1.07% overlaps it. Nothing changed in the code, so this is the run-to-run variance the Performance Book warned about.
- The last three lines are more statistics, each a 95% interval:
  - `slope [15.056 µs 15.136 µs]`: criterion runs sample 1 with some number of iterations, sample 2 with twice as many, and so on to sample 100, and fits a line through total time against iterations. The line's slope is the time per iteration, and it's what the `time:` line reports. `R^2`, near 1, says the points sit close to that line. From the criterion book: "If the R^2 value is low, this may indicate the benchmark isn't doing the same amount of work on each iteration."
  - `mean [15.062 µs 15.148 µs]` and `std. dev. [171.96 ns 263.54 ns]`: the average time per iteration over the samples, and how far the samples spread around it. Here that's 1% to 2% of the mean, a quiet benchmark.
  - `median` and `med. abs. dev.`: the middle sample and the middle distance from it. The outliers barely move them, unlike the mean.

## A group over three inputs

Two numbers at one input say little about how each function grows. A benchmark group runs related benchmarks together, and `BenchmarkId` names each one by function and input:

```console runnable
$ cat benches/count.rs
use criterion::{BenchmarkId, Criterion, criterion_group, criterion_main};
use primes::{count_sieve, count_trial};

fn count(c: &mut Criterion) {
    let mut group = c.benchmark_group("primes below");
    for n in [1_000u32, 10_000, 100_000] {
        group.bench_with_input(BenchmarkId::new("trial", n), &n, |b, &n| {
            b.iter(|| count_trial(n))
        });
        group.bench_with_input(BenchmarkId::new("sieve", n), &n, |b, &n| {
            b.iter(|| count_sieve(n))
        });
    }
    group.finish();
}

criterion_group!(benches, count);
criterion_main!(benches);
$ cargo bench -- --list
   Compiling primes v0.1.0 (/home/learner/lab/primes)
    Finished `bench` profile [optimized] target(s) in 0.84s
     Running benches/count.rs (target/release/deps/count-721848ba62c85358)
Gnuplot not found, using plotters backend
primes below/trial/1000: benchmark
primes below/sieve/1000: benchmark
primes below/trial/10000: benchmark
primes below/sieve/10000: benchmark
primes below/trial/100000: benchmark
primes below/sieve/100000: benchmark

$ cargo bench -- --warm-up-time 1 --measurement-time 3 --save-baseline before
    Finished `bench` profile [optimized] target(s) in 0.01s
     Running benches/count.rs (target/release/deps/count-721848ba62c85358)
Gnuplot not found, using plotters backend
Benchmarking primes below/trial/1000
Benchmarking primes below/trial/1000: Warming up for 1.0000 s
Benchmarking primes below/trial/1000: Collecting 100 samples in estimated 3.0032 s (1.0M iterations)
Benchmarking primes below/trial/1000: Analyzing
primes below/trial/1000 time:   [2.9013 µs 2.9092 µs 2.9176 µs]
Found 5 outliers among 100 measurements (5.00%)
  4 (4.00%) high mild
  1 (1.00%) high severe
Benchmarking primes below/sieve/1000
Benchmarking primes below/sieve/1000: Warming up for 1.0000 s
Benchmarking primes below/sieve/1000: Collecting 100 samples in estimated 3.0005 s (2.6M iterations)
Benchmarking primes below/sieve/1000: Analyzing
primes below/sieve/1000 time:   [1.1659 µs 1.1684 µs 1.1709 µs]
Found 5 outliers among 100 measurements (5.00%)
  4 (4.00%) high mild
  1 (1.00%) high severe
Benchmarking primes below/trial/10000
Benchmarking primes below/trial/10000: Warming up for 1.0000 s
Benchmarking primes below/trial/10000: Collecting 100 samples in estimated 3.0444 s (35k iterations)
Benchmarking primes below/trial/10000: Analyzing
primes below/trial/10000
                        time:   [85.955 µs 86.215 µs 86.577 µs]
Found 2 outliers among 100 measurements (2.00%)
  2 (2.00%) high severe
Benchmarking primes below/sieve/10000
Benchmarking primes below/sieve/10000: Warming up for 1.0000 s
Benchmarking primes below/sieve/10000: Collecting 100 samples in estimated 3.0069 s (197k iterations)
Benchmarking primes below/sieve/10000: Analyzing
primes below/sieve/10000
                        time:   [15.095 µs 15.129 µs 15.166 µs]
Found 3 outliers among 100 measurements (3.00%)
  3 (3.00%) high mild
Benchmarking primes below/trial/100000
Benchmarking primes below/trial/100000: Warming up for 1.0000 s
Benchmarking primes below/trial/100000: Collecting 100 samples in estimated 3.0159 s (1500 iterations)
Benchmarking primes below/trial/100000: Analyzing
primes below/trial/100000
                        time:   [1.9740 ms 1.9853 ms 2.0039 ms]
Found 12 outliers among 100 measurements (12.00%)
  7 (7.00%) high mild
  5 (5.00%) high severe
Benchmarking primes below/sieve/100000
Benchmarking primes below/sieve/100000: Warming up for 1.0000 s
Benchmarking primes below/sieve/100000: Collecting 100 samples in estimated 3.0275 s (20k iterations)
Benchmarking primes below/sieve/100000: Analyzing
primes below/sieve/100000
                        time:   [149.26 µs 149.84 µs 150.45 µs]
Found 4 outliers among 100 measurements (4.00%)
  3 (3.00%) high mild
  1 (1.00%) high severe
```

- `c.benchmark_group("primes below")` starts a group. Its benchmarks' IDs start with the group's name, and the group's report gets a line chart that compares the functions as the input grows. `group.finish()` ends it.
- `for n in [1_000u32, 10_000, 100_000]`: three inputs, each ten times the last.
- `BenchmarkId::new("trial", n)` is the ID `trial/1000`, a function name and a parameter. With the group's name in front, the full ID is `primes below/trial/1000`.
- `group.bench_with_input(id, &n, |b, &n| ...)` hands the closure the input. The criterion book: "it automatically passes the input through a black_box so that you don't need to call that directly." The closure takes `&n` as a reference, and the pattern `&n` copies the number out.
- `cargo bench -- --list` prints each benchmark's ID with `: benchmark`, and runs nothing. With `[lib] bench = false`, the library's harness isn't there to complain.
- `--warm-up-time 1 --measurement-time 3` shortens the warm-up to one second and the sampling to three, so six benchmarks take under a minute. Shorter runs give wider intervals.
- `--save-baseline before` stores this run's results under the name `before`, for a later run to compare with. A plain run compares with the last run and then replaces it. A named baseline stays until it's saved again.
- `primes below/trial/100000` in `(1500 iterations)` didn't double each sample. At 2 ms an iteration, 1 + 2 + ... + 100 iterations, 5,050, wouldn't fit in 3 seconds, so criterion ran 15 iterations for each of the 100 samples. That's flat sampling, which criterion chooses on its own for slow benchmarks. The criterion book: "SamplingMode::Flat, intended for long-running benchmarks."
- A long ID such as `primes below/trial/10000` doesn't fit before `time:`, so criterion puts the time on the next line.

The times:

| n | trial | sieve | trial ÷ sieve |
| --- | --- | --- | --- |
| 1,000 | 2.9092 µs | 1.1684 µs | 2.5 |
| 10,000 | 86.215 µs | 15.129 µs | 5.7 |
| 100,000 | 1.9853 ms | 149.84 µs | 13.2 |

Each tenfold step in `n` makes the sieve 13 times slower, then 10 times: 1.17 µs, 15.1 µs, 150 µs. It does about the same work per number. Trial division gets 30 times slower, then 23 times: each number costs up to its square root in divisions, so larger numbers cost more each. The gap widens as `n` grows, and a benchmark at a single input would have hidden that. Measuring at the sizes the program meets is the point of a group.

## A faster is_prime, against the baseline

Trial division tries every `d` from 2 up. After 2, no even `d` can divide an odd number, so half of those divisions are wasted. A faster `is_prime` checks 2 once and then only odd divisors:

```console runnable
$ sed -n '3,11p' src/lib.rs
/// Whether `k` is prime: it is 2, or it is odd and no odd number from 3 up
/// to its square root divides it.
pub fn is_prime(k: u32) -> bool {
    if k < 4 {
        return k >= 2;
    }
    k % 2 != 0 && (3..).step_by(2).take_while(|d| d * d <= k).all(|d| k % d != 0)
}

$ cargo test -q 2>&1 | grep 'test result'
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
$ cargo bench -- --warm-up-time 1 --measurement-time 3 --baseline before trial
   Compiling primes v0.1.0 (/home/learner/lab/primes)
    Finished `bench` profile [optimized] target(s) in 0.91s
     Running benches/count.rs (target/release/deps/count-721848ba62c85358)
Gnuplot not found, using plotters backend
Benchmarking primes below/trial/1000
Benchmarking primes below/trial/1000: Warming up for 1.0000 s
Benchmarking primes below/trial/1000: Collecting 100 samples in estimated 3.0015 s (2.4M iterations)
Benchmarking primes below/trial/1000: Analyzing
primes below/trial/1000 time:   [1.2589 µs 1.2662 µs 1.2737 µs]
                        change: [−56.817% −56.617% −56.402%] (p = 0.00 < 0.05)
                        Performance has improved.
Found 6 outliers among 100 measurements (6.00%)
  6 (6.00%) high mild
Benchmarking primes below/trial/10000
Benchmarking primes below/trial/10000: Warming up for 1.0000 s
Benchmarking primes below/trial/10000: Collecting 100 samples in estimated 3.0284 s (91k iterations)
Benchmarking primes below/trial/10000: Analyzing
primes below/trial/10000
                        time:   [33.280 µs 33.461 µs 33.652 µs]
                        change: [−61.386% −61.215% −61.054%] (p = 0.00 < 0.05)
                        Performance has improved.
Benchmarking primes below/trial/100000
Benchmarking primes below/trial/100000: Warming up for 1.0000 s

Warning: Unable to complete 100 samples in 3.0s. You may wish to increase target time to 5.1s, enable flat sampling, or reduce sample count to 50.
Benchmarking primes below/trial/100000: Collecting 100 samples in estimated 5.1458 s (5050 iterations)
Benchmarking primes below/trial/100000: Analyzing
primes below/trial/100000
                        time:   [1.0106 ms 1.0172 ms 1.0260 ms]
                        change: [−49.078% −48.535% −48.115%] (p = 0.00 < 0.05)
                        Performance has improved.
Found 10 outliers among 100 measurements (10.00%)
  6 (6.00%) high mild
  4 (4.00%) high severe
```

- `if k < 4 { return k >= 2; }`: 0 and 1 aren't prime, 2 and 3 are. From 4 on, the general case.
- `k % 2 != 0 &&` rules out even numbers with one division. `(3..).step_by(2)` is 3, 5, 7 and on, the odd divisors.
- `cargo test -q`: the test still passes, so the new `is_prime` gives the same counts. Speed comes second to that.
- `--baseline before` compares with the saved `before` baseline and leaves it as it is. `trial` is the filter, so only the three trial benchmarks ran.
- `change: [−56.817% −56.617% −56.402%] (p = 0.00 < 0.05)` and `Performance has improved.`: 2.9092 µs became 1.2662 µs. The interval is far from zero and far wider than the noise threshold, so criterion calls it an improvement.
  - `trial/10000` went down 61.2%, `trial/100000` 48.5%. Half the divisions, about half the time.
- `Warning: Unable to complete 100 samples in 3.0s.` Now `trial/100000` takes about 1 ms, and criterion chose linear sampling again: `(5050 iterations)`, 1 + 2 + ... + 100. The warning says those wouldn't fit in 3 seconds, and the run took about 5.1 seconds instead. It suggests what to change for next time: a longer `--measurement-time`, flat sampling, or fewer samples with `--sample-size`. The results are still valid.

The same works across branches: `cargo bench -- --save-baseline main` with `main` checked out, then `cargo bench -- --baseline main` on the branch. The criterion book's section on baselines has more ways to combine them.

## What black_box is for

An optimizing compiler removes work it can prove isn't needed, and computes ahead of time what it can. In a benchmark, that work is the thing being measured. `benches/fold.rs` times one more function, `fib`, in three ways, and `is_prime` in two:

```console runnable
$ cat benches/fold.rs
use std::hint::black_box;

use criterion::{Criterion, criterion_group, criterion_main};
use primes::is_prime;

/// The `n`th Fibonacci number, adding in a loop.
fn fib(n: u32) -> u64 {
    let (mut a, mut b) = (0u64, 1u64);
    for _ in 0..n {
        (a, b) = (b, a.wrapping_add(b));
    }
    a
}

fn fold(c: &mut Criterion) {
    c.bench_function("fib constant", |b| b.iter(|| fib(40)));
    c.bench_function("fib black_box", |b| b.iter(|| fib(black_box(40))));
    c.bench_function("fib dropped", |b| {
        b.iter(|| {
            fib(black_box(40));
        })
    });
    c.bench_function("is_prime constant", |b| b.iter(|| is_prime(1_000_003)));
    c.bench_function("is_prime black_box", |b| {
        b.iter(|| is_prime(black_box(1_000_003)))
    });
}

criterion_group!(benches, fold);
criterion_main!(benches);
$ printf '\n[[bench]]\nname = "fold"\nharness = false\n' >> Cargo.toml && cargo bench --bench fold -- --warm-up-time 1 --measurement-time 2
   Compiling primes v0.1.0 (/home/learner/lab/primes)
    Finished `bench` profile [optimized] target(s) in 0.91s
     Running benches/fold.rs (target/release/deps/fold-d0969f37fad4d3fa)
Gnuplot not found, using plotters backend
Benchmarking fib constant
Benchmarking fib constant: Warming up for 1.0000 s
Benchmarking fib constant: Collecting 100 samples in estimated 2.0000 s (7.9B iterations)
Benchmarking fib constant: Analyzing
fib constant            time:   [252.21 ps 253.23 ps 254.27 ps]
Found 3 outliers among 100 measurements (3.00%)
  2 (2.00%) high mild
  1 (1.00%) high severe

Benchmarking fib black_box
Benchmarking fib black_box: Warming up for 1.0000 s
Benchmarking fib black_box: Collecting 100 samples in estimated 2.0000 s (184M iterations)
Benchmarking fib black_box: Analyzing
fib black_box           time:   [10.791 ns 10.827 ns 10.866 ns]
Found 2 outliers among 100 measurements (2.00%)
  1 (1.00%) high mild
  1 (1.00%) high severe

Benchmarking fib dropped
Benchmarking fib dropped: Warming up for 1.0000 s
Benchmarking fib dropped: Collecting 100 samples in estimated 2.0000 s (8.0B iterations)
Benchmarking fib dropped: Analyzing
fib dropped             time:   [250.86 ps 251.52 ps 252.18 ps]
Found 3 outliers among 100 measurements (3.00%)
  2 (2.00%) high mild
  1 (1.00%) high severe

Benchmarking is_prime constant
Benchmarking is_prime constant: Warming up for 1.0000 s
Benchmarking is_prime constant: Collecting 100 samples in estimated 2.0011 s (7.5M iterations)
Benchmarking is_prime constant: Analyzing
is_prime constant       time:   [264.05 ns 264.43 ns 264.82 ns]
Found 5 outliers among 100 measurements (5.00%)
  4 (4.00%) high mild
  1 (1.00%) high severe

Benchmarking is_prime black_box
Benchmarking is_prime black_box: Warming up for 1.0000 s
Benchmarking is_prime black_box: Collecting 100 samples in estimated 2.0009 s (7.4M iterations)
Benchmarking is_prime black_box: Analyzing
is_prime black_box      time:   [268.74 ns 269.35 ns 270.00 ns]
Found 3 outliers among 100 measurements (3.00%)
  1 (1.00%) high mild
  2 (2.00%) high severe
```

- `fib(n)` adds in a loop, `n` times, and returns the `n`th Fibonacci number. It's defined in the benchmark itself.
- `fib constant` calls `fib(40)` with the number written in the code: 253 ps per call, in 7.9 billion iterations. A picosecond is a thousandth of a nanosecond, so that's about a quarter of a nanosecond for 40 additions. The optimizer saw a constant input, ran the loop while compiling, and replaced the call with its answer. The benchmark timed returning a number.
- `fib black_box` passes 40 through `black_box`: 10.8 ns, about 40 times as long. The standard library's description of `black_box`: "An identity function that hints to the compiler to be maximally pessimistic about what black_box could do." It returns its argument unchanged, and the compiler must assume it could have returned anything. So the input isn't known while compiling, and the loop has to run.
- `fib dropped` passes 40 through `black_box` too, but the closure ends with `;`: it computes `fib` and throws the result away. 252 ps, as fast as the constant. Nothing used the result, and `fib` has no other effect, so the optimizer deleted the call. A black-boxed input isn't enough: the result has to be used.
  - The closure in the other benchmarks returns its result, and criterion uses it, as the source below shows.
- `is_prime constant` and `is_prime black_box` both take about 265 ns. Here the optimizer didn't compute `is_prime(1_000_003)` while compiling, and the constant made no difference. It decides function by function, and a different compiler version can decide differently. That's why every input goes through `black_box`, not only the ones that look foldable.
- The longer closures take several lines, as `cargo fmt` lays them out.

How does criterion use the result? In its source, from the registry where Cargo downloaded it:

```console runnable
$ grep -n -A12 'pub fn iter<O, R>' ~/.cargo/registry/src/*/criterion-0.8.2/src/bencher.rs
83:    pub fn iter<O, R>(&mut self, mut routine: R)
84-    where
85-        R: FnMut() -> O,
86-    {
87-        self.iterated = true;
88-        let time_start = Instant::now();
89-        let start = self.measurement.start();
90-        for _ in 0..self.iters {
91-            black_box(routine());
92-        }
93-        self.value = self.measurement.end(start);
94-        self.elapsed_time = time_start.elapsed();
95-    }
$ grep -n 'noise_threshold: ' ~/.cargo/registry/src/*/criterion-0.8.2/src/lib.rs
419:                noise_threshold: 0.01,
```

- `iter` takes `routine`, the closure, which returns some type `O`.
- `let start = self.measurement.start();` starts the clock. `for _ in 0..self.iters` runs the closure as many times as this sample needs. `self.value = self.measurement.end(start);` stops the clock.
- `black_box(routine());` passes each result to `black_box`. The compiler can't prove the result unused, so it can't delete the call that made it. When the closure returns `()`, as `fib dropped` does, there's nothing left to protect.
- `noise_threshold: 0.01`: the default noise threshold, 1%, as promised.

`black_box` has limits. Its documentation: "Note however, that black_box is only (and can only be) provided on a “best-effort” basis. The extent to which it can block optimisations may vary depending upon the platform and code-gen backend used." So a result that looks too fast still deserves suspicion. A time measured in picoseconds, for code that does real work, is a benchmark that measured nothing.

criterion has a `black_box` of its own, deprecated since `std::hint::black_box` became stable. Older examples, including the criterion book's, still import it from `criterion`.

## The files criterion keeps

Everything criterion saves is under `target/criterion`:

```console runnable
$ ls target/criterion
fib black_box
fib constant
fib dropped
is_prime black_box
is_prime constant
primes below
report
sieve 10000
trial 10000
$ ls target/criterion/'primes below' target/criterion/'primes below'/trial/100000
target/criterion/primes below:
1000
10000
100000
report
sieve
trial

target/criterion/primes below/trial/100000:
before
change
new
report
$ ls target/criterion/'primes below'/trial/100000/before
benchmark.json
estimates.json
sample.json
tukey.json
$ python3 -c 'import json; e = json.load(open("target/criterion/primes below/trial/100000/before/estimates.json")); print(sorted(e)); print(e["mean"])'
['mean', 'median', 'median_abs_dev', 'slope', 'std_dev']
{'confidence_interval': {'confidence_level': 0.95, 'lower_bound': 1974043.2146166668, 'upper_bound': 2003915.236699999}, 'point_estimate': 1985310.5813333327, 'standard_error': 8212.73483064798}
```

- One folder for each benchmark outside a group, and one for the group, `primes below`. Spaces in IDs stay spaces in folder names, so paths need quotes. `report` holds `index.html`, the HTML report's front page, which links to every benchmark's page.
- Inside the group, one folder for each function, `trial` and `sieve`, and one for each input, `1000` and on, whose reports compare the two functions at that input. The group's own `report` has the line chart.
- `trial/100000` has:
  - `before`: the baseline saved by `--save-baseline before`.
  - `new`: the last run.
  - `change`: the comparison between the two.
  - `report`: this benchmark's HTML page and its charts, as SVG files.
  - A plain run, with no `--save-baseline`, saves under the default name, `base`. These benchmarks never ran that way, so there's no `base`.
- `estimates.json` holds the statistics: `mean`, `median`, `median_abs_dev`, `slope` and `std_dev`.
- Each has a `point_estimate`, the best guess, and a `confidence_interval` with its bounds and its level, 0.95. The values are nanoseconds: 1,985,310 ns is the 1.9853 ms that the `before` run printed. This flat-sampled run printed the mean: flat sampling has no slope to fit, and its `slope` in the file is `null`.

Tools that track performance over time, in CI for example, read these files rather than the text on the screen.

## Benchmarks in CI

Measuring in CI is unreliable: a shared runner's timings vary more than most changes do. Making sure the benchmarks still compile and run is cheap and reliable:

```console runnable
$ cargo test --benches 2>&1 | grep -v -E '^ +Compiling '
    Finished `test` profile [unoptimized + debuginfo] target(s) in 1.08s
     Running benches/count.rs (target/debug/deps/count-91834c4be94e41cf)
Gnuplot not found, using plotters backend
Testing primes below/trial/1000
Success
Testing primes below/sieve/1000
Success
Testing primes below/trial/10000
Success
Testing primes below/sieve/10000
Success
Testing primes below/trial/100000
Success
Testing primes below/sieve/100000
Success

     Running benches/fold.rs (target/debug/deps/fold-44618bbbcf2b8354)
Gnuplot not found, using plotters backend
Testing fib constant
Success

Testing fib black_box
Success

Testing fib dropped
Success

Testing is_prime constant
Success

Testing is_prime black_box
Success

$ cargo bench --no-run 2>&1 | grep -v -E '^ +Compiling '
    Finished `bench` profile [optimized] target(s) in 0.02s
  Executable benches/count.rs (target/release/deps/count-721848ba62c85358)
  Executable benches/fold.rs (target/release/deps/fold-d0969f37fad4d3fa)
```

- `cargo test --benches` builds the benchmark targets in the `test` profile, `[unoptimized + debuginfo]`, and criterion runs each benchmark once in test mode: `Testing primes below/trial/1000`, `Success`. No warm-up, no samples, no statistics. A benchmark that panics, or that no longer compiles, fails here. The criterion book: "To test that the benchmarks run successfully without performing the measurement or analysis (eg. in a CI setting), use cargo test --benches."
- `--benches` selects benchmark targets only, so the library's unit tests didn't run. `cargo test --all-targets` runs both.
- `cargo bench --no-run` builds the benchmarks with the `bench` profile and stops. `Executable` lines give each program's path. A profiler, as in this module's profiling lesson, runs such a program directly. The criterion book: "Criterion.rs benchmark executables expect a --bench argument on their command line." Cargo adds it, and a program run by hand needs it.

## Summary

| Command or code | What it does |
| --- | --- |
| `cargo add --dev criterion` | criterion as a dev-dependency, built only for tests and benchmarks |
| `[[bench]]` with `name` and `harness = false` | A benchmark target whose `main` is criterion's, not libtest's |
| `[lib]` with `bench = false` | Keeps Cargo from running the library's harness, which rejects criterion's options |
| `c.bench_function(id, \|b\| b.iter(\|\| f(black_box(x))))` | Times `f(x)`, with the input hidden from the optimizer and the result used |
| `criterion_group!` and `criterion_main!` | Collect benchmark functions, and write the `main` that runs them |
| `c.benchmark_group(name)`, `bench_with_input`, `BenchmarkId::new(f, n)` | Related benchmarks with IDs `name/f/n`, inputs passed through `black_box` |
| `cargo bench -- FILTER` | Runs the benchmarks whose ID matches |
| `cargo bench -- --verbose` | Adds the slope, mean and median lines |
| `cargo bench -- --list` | Lists the IDs, runs nothing |
| `cargo bench -- --save-baseline NAME` and `--baseline NAME` | Save a run under a name, and compare with it without replacing it |
| `--warm-up-time S`, `--measurement-time S`, `--sample-size N` | Shorter or longer runs, fewer or more samples |
| `cargo test --benches` | Runs each benchmark once, unoptimized, without measuring |
| `target/criterion/ID/NAME/estimates.json` | The statistics, in nanoseconds |
## Check yourself

```quiz
id: zero-tests
question: "`benches/speed.rs` uses `criterion_group!` and `criterion_main!`. `cargo bench` builds it, prints `Running benches/speed.rs`, then `running 0 tests`, and measures nothing. What's missing?"
options:
  - text: "A `[[bench]]` table for `speed` with `harness = false`, so the program's `main` is criterion's and not libtest's"
    correct: true
  - text: "`#[bench]` on the benchmark function"
    why: "`#[bench]` is the standard library's own benchmark attribute, which needs nightly. criterion's benchmarks are plain functions passed to `criterion_group!`."
  - text: "`--release`, because `cargo bench` builds unoptimized code"
    why: "`cargo bench` already uses the `bench` profile, which inherits from release: the output says `[optimized]`."
explain: "Without `harness = false`, Cargo links the benchmark with libtest, which looks for `#[test]` and `#[bench]` functions, finds none, and ignores the `main` that `criterion_main!` wrote."
```

```quiz
id: unrecognized
question: "`cargo bench -- --save-baseline v1` stops at once with `error: Unrecognized option: 'save-baseline'`, right after `Running unittests src/lib.rs`. What's the cause, and a fix?"
options:
  - text: "Cargo runs the library as a benchmark too, and its libtest harness rejects criterion's option. `bench = false` under `[lib]` stops that"
    correct: true
  - text: "criterion 0.8 renamed the option, so the baseline needs `--baseline v1` instead"
    why: "`--save-baseline` is criterion's option, and `--baseline` does something else: it compares with a baseline without saving one. The error came from the library's harness, before criterion ran."
  - text: "Options for the benchmark go before `--`"
    why: "Before `--` they would go to Cargo, which has no `--save-baseline`. After `--` they go to every benchmark program, and that's the problem: the library's program is one of them."
explain: "`cargo bench --bench NAME -- --save-baseline v1` also works, by running only criterion's program. `[lib] bench = false` fixes it for every run."
```

```quiz
id: dropped
question: "`b.iter(|| { checksum(black_box(&data)); })` reports `time: [251.2 ps 252.0 ps 252.9 ps]`, though `checksum` reads all 64 KiB of `data`. What happened?"
options:
  - text: "The closure throws the result away, and `checksum` has no other effect, so the optimizer deleted the call. Returning the result lets criterion pass it to `black_box`"
    correct: true
  - text: "`black_box` made the input a constant, so the result was computed while compiling"
    why: "It's the reverse: `black_box` hides the input from the compiler, which has to assume it could be anything."
  - text: "The CPU cached the data, and reading 64 KiB from cache takes about 250 ps"
    why: "A quarter of a nanosecond is about one CPU cycle, nowhere near enough to read 64 KiB from any cache. A time like that means the work didn't happen."
explain: "criterion's `iter` runs `black_box(routine())` on every result. With the `;`, the result is `()`, and nothing protects the call that made it."
```

```quiz
id: noise
question: "A second run, with no change to the code, prints `change: [+0.2633% +0.6723% +1.0733%] (p = 0.00 < 0.05)` and `Change within noise threshold.` What does criterion conclude?"
options:
  - text: "The difference is probably real, p is below 0.05, but the interval overlaps criterion's noise band of ±1%, so it's treated as insignificant"
    correct: true
  - text: "The code got 0.67% slower and should be investigated"
    why: "criterion says the reverse: a change this small is in the range that run-to-run variance produces. Nothing in the code changed."
  - text: "The p value is too high, so the measurement failed"
    why: "p = 0.00 is low: a difference of this size would rarely happen by chance. The threshold, not p, is why criterion ignores it."
explain: "Two tests: p says whether the difference is real, the noise threshold says whether it's big enough to matter. criterion 0.8.2's default threshold is 0.01, 1%."
```

```quiz
id: baselines
question: "On `main`, `cargo bench -- --save-baseline main`. Then, on a branch, `cargo bench -- --baseline main`, three times while tuning. What does each of the three runs compare with?"
options:
  - text: "The `main` baseline each time: `--baseline` compares with it and doesn't replace it"
    correct: true
  - text: "The run before it: each run replaces the baseline it compared with"
    why: "That's a plain `cargo bench`, which compares with `base` and then replaces it, and `--save-baseline NAME`, which does the same for its name. `--baseline` only reads."
  - text: "Nothing: a baseline saved on another branch is thrown away when the branch changes"
    why: "Baselines live in `target/criterion`, which a checkout doesn't touch. That's why the recipe works."
explain: "`--save-baseline NAME` compares and then overwrites `NAME`. `--baseline NAME` compares and keeps it."
```

```quiz
id: ci
question: "What does `cargo test --benches` do with criterion benchmarks?"
options:
  - text: "Builds them unoptimized and runs each benchmark's code once, with no warm-up, samples or statistics, and fails if one panics or doesn't build"
    correct: true
  - text: "Runs the full measurement with fewer samples"
    why: "It doesn't measure at all: each benchmark prints `Testing ID` and `Success`. `--quick` or `--sample-size` would shorten a real measurement."
  - text: "Runs the library's unit tests and the benchmarks"
    why: "`--benches` selects benchmark targets only. The library's tests need `--lib`, or `--all-targets` for both."
explain: "That's the cheap, reliable check for CI. Timings from a shared CI machine vary more than most changes do."
```

```quiz
id: groups
question: "`trial` takes 2.9 µs at n = 1,000 and the sieve 1.2 µs. Why benchmark at 10,000 and 100,000 too?"
options:
  - text: "The two grow differently: at 100,000 trial division takes 13 times as long as the sieve, not 2.5 times"
    correct: true
  - text: "criterion needs at least three inputs to compute a confidence interval"
    why: "Every single benchmark has its own interval, from its 100 samples. Inputs have nothing to do with it."
  - text: "Small inputs are always dominated by noise"
    why: "The intervals at n = 1,000 were under 1% wide. The reason is how each function grows."
explain: "A benchmark answers for the input it ran. A group over the sizes the program meets shows which function wins where."
```
## Practice

```task
id: checksum
title: Benchmark two checksums
goal: |
  `~/lab/checksum` is a library with two ways to add up a buffer's bytes: `sum_loop`, with an index, and `sum_iter`, with an iterator. Which is faster, and does the answer depend on the size? Set up criterion to find out:

  - criterion is a dev-dependency, not a dependency of the library.
  - `benches/checksum.rs` is a benchmark group named `checksum`, with four benchmarks: `sum_loop` and `sum_iter` over buffers of 1024 and 65536 bytes. Their IDs are `checksum/loop/1024`, `checksum/iter/1024`, `checksum/loop/65536` and `checksum/iter/65536`, each calling the function its ID names, on a buffer of that size.
  - The inputs reach the functions through `black_box`, either your own call or `bench_with_input`'s, and each closure returns the function's result.
  - `cargo bench -- --list` lists the four IDs, and criterion's own options, such as `--save-baseline`, work after `cargo bench --`.
  - `cargo test --benches` passes.
  - A baseline named `first` holds all four benchmarks' results.

  Leave `src/lib.rs` as it is.
hints:
  - "`cargo add --dev criterion`. Then a `[[bench]]` table with `name = \"checksum\"` and `harness = false`, and a `[lib]` table with `bench = false`, in `Cargo.toml`."
  - "`let mut group = c.benchmark_group(\"checksum\");`, then for each size, a buffer made once, outside `iter`, and `group.bench_with_input(BenchmarkId::new(\"loop\", size), &data, |b, data| b.iter(|| sum_loop(data)));`."
  - "`cargo bench -- --warm-up-time 1 --measurement-time 1 --save-baseline first` measures all four and saves the results as `first`."
folder: /home/learner/lab/checksum
setup: |
  if [ ! -e /home/learner/lab/checksum/Cargo.toml ]; then
    mkdir -p /home/learner/lab/checksum/src
    cd /home/learner/lab/checksum
    printf '[package]\nname = "checksum"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  //! Two ways to add up a buffer's bytes.

  /// The sum of the bytes, read one by one with an index.
  pub fn sum_loop(data: &[u8]) -> u64 {
      let mut total = 0u64;
      let mut i = 0;
      while i < data.len() {
          total += data[i] as u64;
          i += 1;
      }
      total
  }

  /// The sum of the bytes, with an iterator.
  pub fn sum_iter(data: &[u8]) -> u64 {
      data.iter().map(|&b| b as u64).sum()
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn both_add_the_same() {
          let data: Vec<u8> = (0..1000).map(|i| i as u8).collect();
          assert_eq!(sum_loop(&data), sum_iter(&data));
          assert_eq!(sum_loop(&[255, 255]), 510);
      }
  }
  RS
  fi
checks:
  - name: criterion is a dev-dependency, the benchmark has its own main, and the library isn't benchmarked
    run: |
      python3 - <<'PY'
      import tomllib
      try:
          t = tomllib.load(open('/home/learner/lab/checksum/Cargo.toml', 'rb'))
      except Exception:
          print('Cargo.toml does not parse')
          raise SystemExit
      dev = 'yes' if 'criterion' in t.get('dev-dependencies', {}) else 'no'
      normal = 'yes' if 'criterion' in t.get('dependencies', {}) else 'no'
      benches = {b.get('name'): b for b in t.get('bench', [])}
      harness = str(benches['checksum'].get('harness', 'not set')).lower() if 'checksum' in benches else 'no table'
      lib = str(t.get('lib', {}).get('bench', 'not set')).lower()
      print(f'dev: {dev}; normal: {normal}; checksum harness: {harness}; lib bench: {lib}')
      PY
    expect: "dev: yes; normal: no; checksum harness: false; lib bench: false"
  - name: The benchmarks build without a warning, and --list gives the four IDs
    run: |
      rm -rf /var/tmp/checksum-probe && mkdir -p /var/tmp/checksum-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/checksum/ /var/tmp/checksum-probe/
      cd /var/tmp/checksum-probe
      log=$(cargo bench --offline --no-run --target-dir /var/tmp/checksum-target 2>&1) || { echo "the benchmarks don't build: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      w=$(printf '%s\n' "$log" | grep -c '^warning')
      ids=$(cargo bench --offline -q --target-dir /var/tmp/checksum-target -- --list 2>/dev/null | grep ': benchmark$' | sed 's/: benchmark$//' | sort | paste -s -d ' ' -)
      echo "warnings: $w; ids: ${ids:-none}"
    expect: "warnings: 0; ids: checksum/iter/1024 checksum/iter/65536 checksum/loop/1024 checksum/loop/65536"
    timeout: 300
  - name: Each benchmark calls the function its ID names, on a buffer of its size, and cargo test --benches passes
    run: |
      rm -rf /var/tmp/checksum-probe && mkdir -p /var/tmp/checksum-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/checksum/ /var/tmp/checksum-probe/
      cd /var/tmp/checksum-probe
      cat > src/lib.rs <<'RS'
      pub fn sum_loop(data: &[u8]) -> u64 {
          eprintln!("called loop {}", data.len());
          data.iter().map(|&b| b as u64).sum()
      }

      pub fn sum_iter(data: &[u8]) -> u64 {
          eprintln!("called iter {}", data.len());
          data.iter().map(|&b| b as u64).sum()
      }
      RS
      out=$(cargo test --offline --benches --target-dir /var/tmp/checksum-target 2>&1) || { echo "cargo test --benches fails: $(printf '%s\n' "$out" | grep -m 1 -E '^error|panicked')"; exit 0; }
      pairs=$(printf '%s\n' "$out" | awk '/^Testing /{id=$2} /^called /{print id "=" $2 " " $3}' | sort -u | paste -s -d ' ' -)
      n=$(printf '%s\n' "$out" | grep -c '^Success')
      echo "${pairs:-no calls}; passed: $n"
    expect: "checksum/iter/1024=iter 1024 checksum/iter/65536=iter 65536 checksum/loop/1024=loop 1024 checksum/loop/65536=loop 65536; passed: 4"
    timeout: 300
  - name: The inputs go through black_box
    run: |
      f=/home/learner/lab/checksum/benches/checksum.rs
      [ -f "$f" ] || { echo "there's no benches/checksum.rs"; exit 0; }
      if grep -q -E 'black_box|bench_with_input' "$f"; then echo "inputs hidden: yes"; else echo "inputs hidden: no"; fi
    expect: "inputs hidden: yes"
  - name: A baseline named first holds all four benchmarks
    run: |
      cd /home/learner/lab/checksum/target/criterion/checksum 2>/dev/null || { echo "first: no results for the checksum group"; exit 0; }
      found=$(for f in */*/first/estimates.json; do [ -f "$f" ] && echo "${f%/first/estimates.json}"; done | sort | paste -s -d ' ' -)
      echo "first: ${found:-nothing}"
    expect: "first: iter/1024 iter/65536 loop/1024 loop/65536"
solution: |
  cd /home/learner/lab/checksum
  cargo add --dev criterion
  printf '\n[[bench]]\nname = "checksum"\nharness = false\n\n[lib]\nbench = false\n' >> Cargo.toml
  mkdir -p benches
  cat > benches/checksum.rs <<'RS'
  use checksum::{sum_iter, sum_loop};
  use criterion::{BenchmarkId, Criterion, criterion_group, criterion_main};

  fn sums(c: &mut Criterion) {
      let mut group = c.benchmark_group("checksum");
      for size in [1024usize, 65536] {
          let data: Vec<u8> = (0..size).map(|i| i as u8).collect();
          group.bench_with_input(BenchmarkId::new("loop", size), &data, |b, data| {
              b.iter(|| sum_loop(data))
          });
          group.bench_with_input(BenchmarkId::new("iter", size), &data, |b, data| {
              b.iter(|| sum_iter(data))
          });
      }
      group.finish();
  }

  criterion_group!(benches, sums);
  criterion_main!(benches);
  RS
  cargo bench -- --warm-up-time 1 --measurement-time 1 --save-baseline first
```
