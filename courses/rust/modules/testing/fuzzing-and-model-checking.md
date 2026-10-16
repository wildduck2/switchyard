---
id: fuzzing-and-model-checking
title: "Fuzzing and model checking"
summary: "A unit test checks the inputs you thought of, and a property test checks the inputs a strategy makes. A fuzzer makes inputs nobody designed: it mutates bytes, runs the code on them, and keeps the ones that crash. This lesson writes one by hand against a frame reader with a bug in it, watches a deletion-only shrinker fail to get past seven bytes, fixes the shrinker, turns the one-byte input it finds into a unit test, and fixes the parser. It then names what cargo-fuzz and libFuzzer bring that a hand-written loop doesn't, builds typed values out of raw bytes with arbitrary, and turns to threads: a test two threads pass a thousand times in a row, the same test under loom, which runs every interleaving instead of one, the cfg switch that lets library code use loom's atomics or the standard library's, and the check-then-act bug loom finds in a capped counter."
minutes: 55
objectives:
  - "Write a fuzz harness: a seeded generator, a mutator, `catch_unwind`, a corpus and a shrinker"
  - "Shrink a crashing input to a small one, and turn it into a unit test"
  - "Say what cargo-fuzz, libFuzzer and afl.rs add, and what they need to run"
  - "Build typed values from raw bytes with `arbitrary` and its derive"
  - "Run a concurrency test under loom with `RUSTFLAGS=--cfg loom`, and read the number of interleavings"
  - "Switch library code between loom's types and the standard library's with a `cfg(loom)` module"
  - "Bound a model with `LOOM_MAX_PREEMPTIONS`, and say what a bound gives up"
sources:
  - title: The Rust Fuzz Book, Introduction
    url: https://rust-fuzz.github.io/book/introduction.html
  - title: The Rust Fuzz Book, Fuzzing with cargo-fuzz
    url: https://rust-fuzz.github.io/book/cargo-fuzz.html
  - title: loom 0.7.2 on docs.rs
    url: https://docs.rs/loom/0.7.2/loom/
  - title: arbitrary 1.5.0 on docs.rs
    url: https://docs.rs/arbitrary/1.5.0/arbitrary/
  - title: Kani, Getting started
    url: https://model-checking.github.io/kani/
resources:
  - title: loom 0.7.2, MAX_THREADS
    url: https://docs.rs/loom/0.7.2/loom/constant.MAX_THREADS.html
    kind: reference
    note: "The ceiling on the number of threads a model may have. A model that spawns more than this is rejected, not run slowly."
  - title: arbitrary 1.5.0, Unstructured
    url: https://docs.rs/arbitrary/1.5.0/arbitrary/struct.Unstructured.html
    kind: reference
    note: "The source a derived `Arbitrary` reads from: every method that takes bytes off the front, and the ones that say how much is left."
  - title: cargo-fuzz on GitHub
    url: https://github.com/rust-fuzz/cargo-fuzz
    kind: tool
    note: "Installing it, the layout of a `fuzz` directory, and the flags it passes through to libFuzzer."
---

## Inputs nobody wrote down

A unit test runs the inputs you thought of. A property test runs the inputs a strategy makes, which is a much larger set, but still one you described. A fuzzer drops the description: it makes bytes, feeds them in, and watches for the program falling over. The Rust Fuzz Book: "Fuzz testing is a software testing technique used to find security and stability issues by providing pseudo-random data as input to the software."

That works best where bytes are the input already: parsers, decoders, deserializers, anything that reads a file or a packet. The oracle is cheap, too. A property test needs you to say what the right answer is; a fuzzer only needs to notice a panic, and a panic in a parser is a bug whatever the input was.

Threads are the other place where the inputs are not yours to choose. There the input is the schedule: which thread runs when. You can't enumerate schedules by running the test more often, because the operating system keeps picking the same few. loom can: "At a high level, it runs tests many times, permuting the possible concurrent executions of each test according to what constitutes valid executions under the C11 memory model."

This lesson writes a fuzzer by hand, because it fits in a page and because every real fuzzer is the same loop with better parts. Then it runs a thread test under loom. Both end with a failing case small enough to paste into a test.

## A reader, and three tests that pass

A library for the lesson:

```console runnable
$ cargo new --lib fuzzlab
    Creating library `fuzzlab` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

The code reads a stream of frames. Each frame is a length byte and that many bytes of payload; a length byte of 255 means the real length is in the two bytes after it, so a frame can be longer than 255 bytes. Three tests cover two short frames, one long frame, and a frame whose length runs past the end of the input:

```console runnable
$ cat src/lib.rs
//! A frame reader: each frame is a length byte and that many bytes of payload, and a length byte of
//! 255 means the length is the two bytes after it instead.

/// The frames in `bytes`, or `None` if a frame runs off the end.
pub fn frames(bytes: &[u8]) -> Option<Vec<&[u8]>> {
    let mut out = Vec::new();
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == 255 {
            let n = (bytes[i + 1] as usize) << 8 | bytes[i + 2] as usize;
            out.push(bytes.get(i + 3..i + 3 + n)?);
            i += 3 + n;
        } else {
            let n = bytes[i] as usize;
            out.push(bytes.get(i + 1..i + 1 + n)?);
            i += 1 + n;
        }
    }
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn two_short_frames() {
        assert_eq!(
            frames(b"\x03abc\x02de"),
            Some(vec![&b"abc"[..], &b"de"[..]])
        );
    }

    #[test]
    fn one_long_frame() {
        let mut input = vec![255, 1, 0];
        input.extend(std::iter::repeat_n(b'x', 256));
        assert_eq!(frames(&input).map(|f| f[0].len()), Some(256));
    }

    #[test]
    fn a_frame_that_runs_off_the_end() {
        assert_eq!(frames(b"\x09abc"), None);
    }
}
$ cargo test -q --offline --lib 2>&1 | tail -n 3
...
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

`frames` returns `Option<Vec<&[u8]>>`: `None` when the input is malformed, and a vector of slices borrowed from the input when it isn't. Both branches take the payload with `bytes.get(start..end)?`, which returns `None` rather than panicking when the range runs past the end — that's the check the third test exercises. The escape branch reads its two length bytes with `bytes[i + 1]` and `bytes[i + 2]` instead, and nothing has told it those bytes exist.

Three tests, three passes. The code looks careful. Nothing here says which input to try next.

## A fuzzer of your own

A fuzzer is four parts: something that makes inputs, something that runs the code on them, something that notices a crash, and something that makes the crashing input smaller. All four fit in one binary:

```console runnable
$ cat src/bin/fuzz.rs
use fuzzlab::frames;
use std::panic::{self, AssertUnwindSafe};

/// A pseudo-random generator with a seed, so every run makes the same inputs.
struct Rng(u64);

impl Rng {
    fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0
    }

    fn below(&mut self, n: usize) -> usize {
        (self.next() % n as u64) as usize
    }
}

/// `seed` with one byte changed, removed or added.
fn mutate(rng: &mut Rng, seed: &[u8]) -> Vec<u8> {
    let mut out = seed.to_vec();
    match rng.below(3) {
        0 if !out.is_empty() => {
            let i = rng.below(out.len());
            out[i] = rng.below(256) as u8;
        }
        1 if !out.is_empty() => {
            let i = rng.below(out.len());
            out.remove(i);
        }
        _ => {
            let i = rng.below(out.len() + 1);
            out.insert(i, rng.below(256) as u8);
        }
    }
    out
}

/// Whether `input` makes `frames` panic.
fn panics(input: &[u8]) -> bool {
    panic::catch_unwind(AssertUnwindSafe(|| frames(input))).is_err()
}

/// `input` with every byte removed that can go while it still panics.
fn shrink(input: &[u8]) -> Vec<u8> {
    let mut best = input.to_vec();
    let mut i = 0;
    while i < best.len() {
        let mut shorter = best.clone();
        shorter.remove(i);
        if panics(&shorter) {
            best = shorter;
        } else {
            i += 1;
        }
    }
    best
}

fn main() {
    panic::set_hook(Box::new(|_| {}));
    let mut rng = Rng(20261016);
    let mut corpus: Vec<Vec<u8>> = vec![b"\x03abc\x02de".to_vec()];
    for case in 1..=200_000u32 {
        let seed = &corpus[rng.below(corpus.len())];
        let input = mutate(&mut rng, seed);
        if panics(&input) {
            let small = shrink(&input);
            let _ = panic::take_hook();
            println!("case {case} panicked: {input:?}");
            println!("shrunk to: {small:?}");
            return;
        }
        if input.len() < 32 {
            corpus.push(input);
        }
    }
    let _ = panic::take_hook();
    println!("200000 cases, no panic");
}
$ cargo run -q --offline --bin fuzz
case 3881 panicked: [5, 99, 2, 185, 201, 101, 255]
shrunk to: [5, 99, 2, 185, 201, 101, 255]
```

Part by part.

`Rng` is xorshift64: three shifts and three exclusive ors, which is a poor generator for anything that needs real randomness and a fine one here. It takes a seed, and the seed is a constant, so every run of this binary makes exactly the same inputs in the same order. A fuzzer whose runs don't repeat is a fuzzer whose failures you can't reproduce.

`mutate` makes a new input from an old one by changing one byte, removing one byte, or inserting one. It doesn't make inputs from nothing: it starts from something that already got some way into the parser, which is why a corpus matters more than the mutator does. The guards `0 if !out.is_empty()` fall through to the insert arm for an empty seed, so there's always something to do.

`panics` runs the parser inside `panic::catch_unwind`. The closure is wrapped in `AssertUnwindSafe` because `&[u8]` is borrowed across the boundary and the compiler wants to be told that a panic can't leave it in a torn state; for a read-only slice that's true. `catch_unwind` returns `Err` when the closure panicked, so `is_err` is the whole crash oracle.

`main` silences the panic hook with `panic::set_hook(Box::new(|_| {}))` before the loop, so the thousands of caught panics during shrinking don't print anything, and puts the real hook back with `take_hook` before printing the result. The corpus starts with one valid input and grows with every mutant under 32 bytes — not only the interesting ones, which is where a real fuzzer does better.

The run finds a panic at case 3881. The input is seven bytes. The shrinker gives back the same seven bytes.

## A shrinker that can cut the front

The shrinker tries removing one byte at a time and keeps any removal that still panics. For this input, no single removal does. The crashing byte is the 255 at the end, and 255 is only read as a length escape when the walk lands on it: the leading 5 takes the next five bytes as a payload, which leaves the walk at index 6, the last byte. Remove the 5 and the new first byte, 99, asks for 99 bytes that aren't there, so `frames` returns `None`. Remove any other byte and the first frame swallows the 255 as part of its payload, and the walk ends at the end of the input. Either way, no panic. Every single-byte deletion passes, so the shrinker stops with the input it started with.

What it never tries is throwing away the whole front. Three lines do that:

```console runnable
$ sed -n "/fn shrink/,/^}/p" src/bin/fuzz.rs
fn shrink(input: &[u8]) -> Vec<u8> {
    let mut best = input.to_vec();
    for cut in 1..best.len() {
        if panics(&best[cut..]) {
            best = best[cut..].to_vec();
            break;
        }
    }
    let mut i = 0;
    while i < best.len() {
        let mut shorter = best.clone();
        shorter.remove(i);
        if panics(&shorter) {
            best = shorter;
        } else {
            i += 1;
        }
    }
    best
}
$ cargo run -q --offline --bin fuzz
case 3881 panicked: [5, 99, 2, 185, 201, 101, 255]
shrunk to: [255]
```

For each cut point, it asks whether the input from that point on still panics, and takes the first one that does. The first cut that works is the last byte on its own. After that the byte-at-a-time loop has nothing left to remove, and the report is one byte: `[255]`.

That is the input to remember. A length escape with nothing after it.

## The case, as a test

A fuzz finding is not a regression test until it's written down as one. In `mod tests`, with `\xff` for the byte 255:

```rust
#[test]
fn a_length_escape_at_the_very_end() {
    assert_eq!(frames(b"\xff"), None);
}
```

```console runnable
$ cargo test -q --offline --lib 2>&1 | tail -n 12

thread 'tests::a_length_escape_at_the_very_end' (2774) panicked at src/lib.rs:10:22:
index out of bounds: the len is 1 but the index is 1
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::a_length_escape_at_the_very_end

test result: FAILED. 3 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

The failure names the line: `src/lib.rs:10:22` is `bytes[i + 1]` in the escape branch, and the message is the index out of bounds one, with the length 1 and the index 1. Three tests still pass; the new one fails. This is the same shape as the regression file a property test keeps, except that here you copy the case in by hand.

## The fix

The escape branch should answer the way the rest of the function does: when the bytes aren't there, return `None`.

```console runnable
$ sed -n "/if bytes\[i\] == 255/,+4p" src/lib.rs
        if bytes[i] == 255 {
            let n = (*bytes.get(i + 1)? as usize) << 8 | *bytes.get(i + 2)? as usize;
            out.push(bytes.get(i + 3..i + 3 + n)?);
            i += 3 + n;
        } else {
$ cargo test -q --offline --lib 2>&1 | tail -n 3
....
test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ cargo run -q --offline --bin fuzz
200000 cases, no panic
```

`bytes.get(i + 1)` is `Option<&u8>`, so `?` gives a `&u8` and `*` makes it a `u8` to cast. Four tests pass, and the fuzzer that found the bug runs its full 200,000 cases without finding another.

That last line is worth being honest about: it says this fuzzer, with this seed, this mutator and this corpus, found nothing in 200,000 tries. It does not say the parser has no bugs.

## What cargo-fuzz adds

The hand-written loop is a toy next to the real tools. The Fuzz Book names two: "There are two tools for fuzzing Rust code documented in this book: afl.rs and cargo-fuzz." Neither is installed here, and neither would run if it were:

```console runnable
$ cargo fuzz --help
error: no such command: `fuzz`

help: a command with a similar name exists: `fix`

$ command -v clang || echo "clang is not installed here"
clang is not installed here
```

`cargo fuzz` is not a built-in command, and cargo guesses you meant `cargo fix`. Installing it wouldn't be enough: cargo-fuzz builds the target with LLVM's sanitizer and coverage instrumentation, which needs a C toolchain and, for the default address sanitizer, a nightly toolchain. This sandbox has neither, and the lesson doesn't pretend otherwise.

What those tools do differently is worth knowing even when you can't run them:

- **Coverage guidance.** The Fuzz Book: "cargo-fuzz is itself not a fuzzer, but a tool to invoke a fuzzer. Currently, the only fuzzer it supports is libFuzzer (through the libfuzzer-sys crate), but it could be extended to support other fuzzers in the future." libFuzzer instruments every branch, and keeps a mutant only when it reaches an edge no earlier input reached. The corpus becomes a small set of inputs that between them cover the parser. The loop above keeps every mutant under 32 bytes, interesting or not, and so spends most of its time re-testing the same path.
- **Sanitizers.** A panic is not the only way to be wrong. Address sanitizer catches a read past the end of a heap allocation in `unsafe` code, which in a release build might return a plausible byte and no error at all. [[unsafe-rust]] is where that matters most.
- **A corpus on disk.** cargo-fuzz keeps its corpus in a directory, so the inputs that took an hour to discover are there for the next run, and for the next version of the code.
- **A written entry point.** A libFuzzer target is a `fuzz_target!` macro around a function taking `&[u8]`, and the runner owns the loop, the timeout and the crash files. There's nothing to get wrong in the harness itself.

The hand-written version keeps one advantage: it runs anywhere a `cargo run` runs, including here.

## Bytes into values

A parser takes bytes, so a byte fuzzer suits it. Most functions take types. The arbitrary crate bridges the two: "This trait provides an Arbitrary trait to produce well-typed, structured values, from raw, byte buffers. It is generally intended to be used with fuzzers like AFL or libFuzzer."

```console runnable
$ cargo add --dev arbitrary --features derive
    Updating crates.io index
      Adding arbitrary v1.5.0 to dev-dependencies
             Features:
             + derive
             + derive_arbitrary
```

The derive feature brings in the `derive_arbitrary` proc macro, which writes the trait for a type whose fields all implement it:

```console runnable
$ cat examples/structured.rs
use arbitrary::{Arbitrary, Unstructured};

/// A command a key-value server might be sent.
#[derive(Arbitrary, Debug)]
#[allow(
    dead_code,
    reason = "the fields are here to be built from bytes and printed"
)]
enum Command {
    Get { key: String },
    Set { key: String, value: Vec<u8> },
    Delete { key: String },
}

fn main() {
    for bytes in [
        &b"\x00key"[..],
        &b"\x01keyvalue"[..],
        &b"\x02gone"[..],
        &b"\x01"[..],
    ] {
        let mut u = Unstructured::new(bytes);
        println!("{:?} -> {:?}", bytes, Command::arbitrary(&mut u));
    }
}
$ cargo run -q --offline --example structured
[0, 107, 101, 121] -> Ok(Set { key: "", value: [] })
[1, 107, 101, 121, 118, 97, 108, 117, 101] -> Ok(Set { key: "v", value: [108, 0] })
[2, 103, 111, 110, 101] -> Ok(Set { key: "", value: [] })
[1] -> Ok(Get { key: "" })
```

`Unstructured::new(bytes)` wraps the input, and `Command::arbitrary(&mut u)` takes bytes off it until it has a variant and its fields. Four inputs, four values, and the mapping is not the obvious one: the first byte is not the tag. Which bytes decide the variant is arbitrary's business and changes between versions; what matters is that the same bytes always give the same value, and that running out of bytes is not an error — the one-byte input still produced a `Command`, with an empty key.

The `#[allow(dead_code, reason = …)]` is there because nothing reads the fields: the derive writes them and `Debug` prints them, and neither counts as a read for the dead-code lint.

In a real libFuzzer target the signature is `|cmd: Command|` and the runner does the conversion. Here the point is narrower: a fuzzer's mutations stay byte mutations, and `Arbitrary` turns them into type-shaped mutations without you writing a generator.

## A thread test that passes a thousand times

Now the other kind of input. Two threads, one increment each, written the long way as a load and a store:

```console runnable
$ cat tests/threads.rs
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering::SeqCst};
use std::thread;

/// Two threads, one increment each, read and written as separate steps.
#[test]
fn two_increments_land() {
    for _ in 0..1000 {
        let n = Arc::new(AtomicUsize::new(0));
        let ts: Vec<_> = (0..2)
            .map(|_| {
                let n = n.clone();
                thread::spawn(move || {
                    let v = n.load(SeqCst);
                    n.store(v + 1, SeqCst);
                })
            })
            .collect();
        for t in ts {
            t.join().unwrap();
        }
        assert_eq!(n.load(SeqCst), 2, "an increment was lost");
    }
}
$ cargo test -q --offline --test threads 2>&1 | tail -n 3
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.04s
```

A thousand rounds, and the count is 2 every time. That result is close to meaningless. The window between the load and the store is a few instructions wide, and the operating system almost never preempts a thread inside it, so a thousand rounds is a thousand samples of the same schedule. The loom documentation is blunt about the practice: "Historically, the strategy for testing concurrent code has been to run tests in loops and hope that an execution fails. Or to place the testing host under load while running the test suite in an attempt to produce less frequently exercised executions." And about its value: "this kind of testing is not reliable, and, in the event an iteration should fail, debugging the cause is exceedingly difficult."

The bug is plainly there in the source. Two threads that both load 0, then both store 1, lose an increment. Nothing in the test run says so.

## loom runs the schedules

loom replaces the thread and atomic types with modelled ones and runs the closure once per schedule. It's needed only when the loom cfg is set, so it goes in a dependency table for that cfg:

```console runnable
$ cargo add --dev --target 'cfg(loom)' loom
    Updating crates.io index
      Adding loom v0.7.2 to dev-dependencies for target `cfg(loom)`
             Features:
             - checkpoint
             - futures
             - pin-utils
             - serde
             - serde_json
    Updating crates.io index
     Locking 30 packages to highest Rust 1.99.0 compatible versions
      Adding aho-corasick v1.1.5
      Adding cc v1.8.0
      Adding cfg-if v1.0.5
      Adding find-msvc-tools v0.1.14
      Adding generator v0.8.11
      Adding lazy_static v1.5.1
      Adding libc v0.2.190
      Adding log v0.4.34
      Adding loom v0.7.2
      Adding matchers v0.2.0
      Adding memchr v2.8.3
      Adding nu-ansi-term v0.50.3
      Adding once_cell v1.21.4
      Adding pin-project-lite v0.2.17
      Adding regex-automata v0.4.18
      Adding regex-syntax v0.8.11
      Adding rustversion v1.0.23
      Adding scoped-tls v1.0.1
      Adding sharded-slab v0.1.7
      Adding shlex v2.0.1
      Adding smallvec v1.16.3
      Adding thread_local v1.1.10
      Adding tracing v0.1.44
      Adding tracing-core v0.1.36
      Adding tracing-log v0.2.0
      Adding tracing-subscriber v0.3.23
      Adding valuable v0.1.1
      Adding windows-link v0.2.1
      Adding windows-result v0.4.1
      Adding windows-sys v0.61.2
```

The table name `cfg(loom)` makes cargo apply it only when the configuration matches, the same way `cfg(windows)` works, and `--dev` keeps it to the test build. The one crate brings in thirty, because the model is a scheduler with its own tracing.

The same test, in `tests/loom.rs`, written against loom's types. The static `RUNS` counter is an ordinary `std` atomic — deliberately, since loom shouldn't model it — and counts how many times the closure ran:

```console runnable
$ cat tests/loom.rs
#![cfg(loom)]

use loom::sync::Arc;
use loom::sync::atomic::{AtomicUsize, Ordering::SeqCst};
use loom::thread;
use std::sync::atomic::{AtomicUsize as Schedules, Ordering::Relaxed};

static RUNS: Schedules = Schedules::new(0);

/// The same two threads, run by loom instead of by the operating system.
#[test]
fn two_increments_land() {
    loom::model(|| {
        RUNS.fetch_add(1, Relaxed);
        let n = Arc::new(AtomicUsize::new(0));
        let ts: Vec<_> = (0..2)
            .map(|_| {
                let n = n.clone();
                thread::spawn(move || {
                    let v = n.load(SeqCst);
                    n.store(v + 1, SeqCst);
                })
            })
            .collect();
        for t in ts {
            t.join().unwrap();
        }
        assert_eq!(n.load(SeqCst), 2, "an increment was lost");
    });
    println!("{} interleavings", RUNS.load(Relaxed));
}
$ RUSTFLAGS="--cfg loom" cargo test -q --test loom
warning: unexpected `cfg` condition name: `loom`
 --> tests/loom.rs:1:8
  |
1 | #![cfg(loom)]
  |        ^^^^
  |
  = help: expected names are: `docsrs`, `feature`, and `test` and 34 more
  = help: consider using a Cargo feature instead
  = help: or consider adding in `Cargo.toml` the `check-cfg` lint config for the lint:
           [lints.rust]
           unexpected_cfgs = { level = "warn", check-cfg = ['cfg(loom)'] }
  = help: or consider adding `println!("cargo::rustc-check-cfg=cfg(loom)");` to the top of the `build.rs`
  = note: see <https://doc.rust-lang.org/nightly/rustc/check-cfg/cargo-specifics.html> for more information about checking conditional configuration
  = note: `#[warn(unexpected_cfgs)]` on by default


running 1 test
two_increments_land --- FAILED

failures:

---- two_increments_land stdout ----

thread 'two_increments_land' (6942) panicked at tests/loom.rs:28:9:
assertion `left == right` failed: an increment was lost
  left: 1
 right: 2
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    two_increments_land

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--test loom`
```

Two things in that output. The first is a warning: rustc checks cfg names against the list cargo gives it, and `loom` isn't one of them, so it assumes a typo. The second is the failure, on the first schedule it tried: one increment, not two, with the message from the assertion.

The file starts with `#![cfg(loom)]` so that a plain `cargo test` compiles it to nothing; without that, the loom imports would fail to resolve in a build that has no loom.

## Telling rustc about the cfg

The warning text contains its own fix. Pasting those two lines into `Cargo.toml` tells rustc that `loom` is a cfg name this crate expects:

```console runnable
$ tail -n 2 Cargo.toml
[lints.rust]
unexpected_cfgs = { level = "warn", check-cfg = ['cfg(loom)'] }
$ RUSTFLAGS="--cfg loom" cargo test -q --test loom 2>&1 | grep -E "^(warning|test result)"
test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

The warning is gone and the failure is unchanged, which is the point: `check-cfg` changes nothing about the build, only about what rustc is prepared to see. The loom documentation recommends this spelling over a cargo feature: "It is recommended to use a loom cfg flag to signal using the loom types." A feature would be visible to `cargo build --all-features`, and a loom build is not a build you want anyone to get by accident.

## One instruction instead of two

The fix is the one the load and the store were pretending to be: a single read-modify-write.

```console runnable
$ sed -n "/thread::spawn/,+2p" tests/loom.rs
                thread::spawn(move || {
                    n.fetch_add(1, SeqCst);
                })
$ RUSTFLAGS="--cfg loom" cargo test -q --test loom -- --nocapture

running 1 test
27 interleavings
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

27 interleavings, all of them ending with 2. The number is the whole report: loom ran the closure 27 times, with a different schedule each time, and none of them lost an increment. It is not 2 to the power of anything, because loom prunes schedules it can prove equivalent: "if two threads read from the same atomic variable, loom does not attempt another execution given that the order in which two threads read from the same atomic cannot impact the execution."

Compare that with the std test. A thousand runs, one schedule. Twenty-seven runs, every schedule.

## One more thread

Add a third thread, and a third increment to expect:

```console runnable
$ sed -n "/let ts:/p;/assert_eq!/p" tests/loom.rs
        let ts: Vec<_> = (0..3)
        assert_eq!(n.load(SeqCst), 3, "an increment was lost");
$ RUSTFLAGS="--cfg loom" cargo test -q --test loom -- --nocapture

running 1 test
6225 interleavings
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.50s
```

27 becomes 6,225. The documentation says to expect it: "The number of possible execution interleavings grows exponentially with the number of threads, as each possible execution of each additional thread must be taken into account for each possible execution of the current threads." There's a hard ceiling too — `loom::MAX_THREADS`, which the next section prints as 5 — and a model that needs more threads than that is rejected rather than run.

When a model gets too big, you stop asking for all of it. A preemption is the scheduler stopping one thread to run another, and bounding the number of them bounds the exploration:

```console runnable
$ RUSTFLAGS="--cfg loom" cargo test -q --test loom -- --nocapture | grep interleavings
6225 interleavings
$ LOOM_MAX_PREEMPTIONS=2 RUSTFLAGS="--cfg loom" cargo test -q --test loom -- --nocapture | grep interleavings
290 interleavings
$ LOOM_MAX_PREEMPTIONS=1 RUSTFLAGS="--cfg loom" cargo test -q --test loom -- --nocapture | grep interleavings
42 interleavings
```

6,225 without a bound, 290 with at most two preemptions, 42 with at most one. What a bound gives up is any bug that needs three or more preemptions to show, and loom's own advice is that there are few of those: "In practice, setting the thread pre-emption bound to 2 or 3 is enough to catch most bugs while significantly reducing the number of possible executions."

The other lever is the build. loom runs the closure thousands of times, so the compiler's work is amortised and the runtime isn't: "you will generally want to run loom tests with --release since loom must execute each test closure a large number of times, at which point the speed win from optimized code makes a big difference."

## Library code that can be either

So far the type under test lived in the test file, where using `loom::sync::atomic::AtomicUsize` is easy. Library code has to work both ways: "when not running loom tests, the std should be used, since the loom runtime won't be active. This means that library code will need to use conditional compilation to decide which types to use."

The library now uses loom types itself, so loom stops being a dev-dependency and becomes a dependency of the `cfg(loom)` build:

```console runnable
$ cargo remove --dev --target 'cfg(loom)' loom
    Removing loom from dev-dependencies for target `cfg(loom)`
$ cargo add --target 'cfg(loom)' loom
    Updating crates.io index
      Adding loom v0.7.2 to dependencies for target `cfg(loom)`
             Features:
             - checkpoint
             - futures
             - pin-utils
             - serde
             - serde_json
    Updating crates.io index
```

The recommended shape is one module that re-exports whichever set is in play: "One common strategy to use the right types with and without loom is to create a module in your crate named sync or any other name of your choosing. In this module, list out the types that need to be toggled between loom and std".

```console runnable
$ cat src/sync.rs
//! The concurrency types the library uses: loom's under `--cfg loom`, the standard library's
//! otherwise.

#[cfg(loom)]
pub(crate) use loom::sync::atomic::AtomicUsize;

#[cfg(not(loom))]
pub(crate) use std::sync::atomic::AtomicUsize;
$ cat src/capped.rs
//! A count several threads add to, which must never go above its cap.

use crate::sync::AtomicUsize;
use std::sync::atomic::Ordering::SeqCst;

/// A count with a ceiling.
pub struct Capped {
    n: AtomicUsize,
    cap: usize,
}

impl Capped {
    /// A new count of 0 that will never go above `cap`.
    pub fn new(cap: usize) -> Self {
        Self {
            n: AtomicUsize::new(0),
            cap,
        }
    }

    /// Adds `k` unless that would pass the cap. Whether it added.
    pub fn add(&self, k: usize) -> bool {
        let n = self.n.load(SeqCst);
        if n + k > self.cap {
            return false;
        }
        self.n.store(n + k, SeqCst);
        true
    }

    /// The count now.
    pub fn get(&self) -> usize {
        self.n.load(SeqCst)
    }
}
$ head -n 6 src/lib.rs
//! A frame reader: each frame is a length byte and that many bytes of payload, and a length byte of
//! 255 means the length is the two bytes after it instead.

pub mod capped;
mod sync;
```

Every other file writes `use crate::sync::AtomicUsize` and never mentions loom. `Capped` is a counter with a ceiling: `add` is supposed to take the count up by `k` unless that would pass the cap, and say whether it did.

Note what `sync` does not re-export: `Ordering`. loom takes the standard library's `Ordering` values, so that import stays as it is.

## The check and the act

The test that matters is not about the number ending up right. It's about `add` telling the truth: if two threads both get `true`, the count must have gone up twice.

```console runnable
$ cat tests/capped.rs
#![cfg(loom)]

use fuzzlab::capped::Capped;
use loom::sync::Arc;
use loom::thread;
use std::sync::atomic::{AtomicUsize as Schedules, Ordering::Relaxed};

static RUNS: Schedules = Schedules::new(0);

/// Two threads add 1 to a count whose cap is 1. One of them must be turned away.
#[test]
fn two_adds_never_pass_the_cap() {
    loom::model(|| {
        RUNS.fetch_add(1, Relaxed);
        let c = Arc::new(Capped::new(1));
        let ts: Vec<_> = (0..2)
            .map(|_| {
                let c = c.clone();
                thread::spawn(move || c.add(1))
            })
            .collect();
        let added = ts
            .into_iter()
            .map(|t| t.join().unwrap())
            .filter(|&ok| ok)
            .count();
        assert_eq!(
            c.get(),
            added,
            "the count and the adds that said yes disagree"
        );
    });
    println!("{} interleavings", RUNS.load(Relaxed));
}
$ RUSTFLAGS="--cfg loom" cargo test -q --test capped

thread 'two_adds_never_pass_the_cap' (8218) panicked at tests/capped.rs:27:9:
assertion `left == right` failed: the count and the adds that said yes disagree
  left: 1
 right: 2
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    two_adds_never_pass_the_cap

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--test capped`
```

With a cap of 1 and two threads adding 1, one of them has to be turned away. loom finds the schedule where neither is: both load 0, both decide there's room, both store 1. The count is 1 and two callers were told they added. A check and an act with a gap between them is the oldest concurrency bug there is, and the only reason a thousand rounds of real threads would not have shown it is that the gap is three instructions long.

## When the failure is deep

This failure came on loom's first execution, so the assertion is the whole story. A real model is tens of millions of executions, the failure is somewhere in the middle, and what you want is that one schedule and nothing else. loom has four environment variables for that: `LOOM_LOG` turns on a trace that marks every thread switch, `LOOM_LOCATION` adds source locations to panic messages, and `LOOM_CHECKPOINT_FILE` with `LOOM_CHECKPOINT_INTERVAL` save the execution path so the next run can start from it. The docs' recipe is to save a checkpoint, then run again with an interval of 1 so that the failing permutation is the first one, then turn the log on for that single execution.

The checkpoint half needs something the default build doesn't have:

```console runnable
$ LOOM_CHECKPOINT_INTERVAL=1 LOOM_CHECKPOINT_FILE=capped.json RUSTFLAGS="--cfg loom" cargo test -q --test capped 2>&1 | tail -n 5
    two_adds_never_pass_the_cap

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--test capped`
$ LOOM_CHECKPOINT_INTERVAL=1 LOOM_CHECKPOINT_FILE=capped.json RUSTFLAGS="--cfg loom" cargo test -q --test capped -- --nocapture 2>&1 | head -n 6

running 1 test

thread 'two_adds_never_pass_the_cap' (11785) panicked at /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/loom-0.7.2/src/model.rs:276:9:
not compiled with `checkpoint` feature
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

The first run reports a failing test, which looks like the assertion and isn't. The test's own output, which `cargo test` only shows with `--nocapture`, names the real panic: loom was not built with the feature that writes checkpoint files, and serialising an execution needs serde. Asking for it brings both in:

```console runnable
$ cargo add --target 'cfg(loom)' loom --features checkpoint
    Updating crates.io index
      Adding loom v0.7.2 to dependencies for target `cfg(loom)`
             Features:
             + checkpoint
             + serde
             + serde_json
             - futures
             - pin-utils
$ LOOM_CHECKPOINT_INTERVAL=1 LOOM_CHECKPOINT_FILE=capped.json RUSTFLAGS="--cfg loom" cargo test -q --test capped 2>&1 | tail -n 8


failures:
    two_adds_never_pass_the_cap

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--test capped`
```

With the feature in, the run writes the execution path to `capped.json`, and the docs' recipe carries on from there: run again with the same file and an interval of 1, and "The test should fail on the first permutation, effectively isolating the failure scenario." Add `LOOM_LOG=trace` and `LOOM_LOCATION=1` to that second run, and the trace covers one execution instead of millions.

## A fix that compiles under one model and not the other

`fetch_update` reads, applies a closure, and writes, retrying if the value moved under it. Returning `None` from the closure means no update, which is exactly the over-the-cap case:

```console runnable
$ sed -n "/pub fn add/,+5p" src/capped.rs
    pub fn add(&self, k: usize) -> bool {
        self.n
            .fetch_update(SeqCst, SeqCst, |n| (n + k <= self.cap).then_some(n + k))
            .is_ok()
    }

$ RUSTFLAGS="--cfg loom" cargo test -q --test capped -- --nocapture

running 1 test
54 interleavings, 5 threads at most
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

54 interleavings, no failure, and the number of threads loom will model at most, printed from `loom::MAX_THREADS`. But the plain build has an opinion:

```console runnable
$ cargo clippy -q --offline --all-targets
warning: use of deprecated method `std::sync::atomic::Atomic::<usize>::fetch_update`: renamed to `try_update` for consistency
  --> src/capped.rs:24:14
   |
24 |             .fetch_update(SeqCst, SeqCst, |n| (n + k <= self.cap).then_some(n + k))
   |              ^^^^^^^^^^^^
   |
   = note: `#[warn(deprecated)]` on by default
help: replace the use of the deprecated method
   |
24 -             .fetch_update(SeqCst, SeqCst, |n| (n + k <= self.cap).then_some(n + k))
24 +             .try_update(SeqCst, SeqCst, |n| (n + k <= self.cap).then_some(n + k))
   |
```

The standard library renamed the method in this version. Taking the advice fixes the plain build and breaks the other one:

```console runnable
$ sed -n "/pub fn add/,+4p" src/capped.rs
    pub fn add(&self, k: usize) -> bool {
        self.n
            .try_update(SeqCst, SeqCst, |n| (n + k <= self.cap).then_some(n + k))
            .is_ok()
    }
$ cargo clippy --offline --all-targets
    Checking fuzzlab v0.1.0 (/home/learner/lab/fuzzlab)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
$ RUSTFLAGS="--cfg loom" cargo test -q --test capped
error[E0599]: no method named `try_update` found for struct `AtomicUsize` in the current scope
  --> src/capped.rs:24:14
   |
23 | /         self.n
24 | |             .try_update(SeqCst, SeqCst, |n| (n + k <= self.cap).then_some(n + k))
   | |_____________-^^^^^^^^^^
   |
help: there is a method `fetch_update` with a similar name
   |
24 -             .try_update(SeqCst, SeqCst, |n| (n + k <= self.cap).then_some(n + k))
24 +             .fetch_update(SeqCst, SeqCst, |n| (n + k <= self.cap).then_some(n + k))
   |
```

Clippy is happy; loom has no method by that name, and helpfully suggests the one it does have. This is the drop-in replacement not quite being a drop-in: "Most of loom's type are drop-in replacements for their counterpart in std, but sometimes there are minor API differences that you must work around."

Three ways out: keep `fetch_update` and allow the deprecation, write the call twice under `cfg(loom)`, or use a method both agree on. The compare-and-exchange loop is what `fetch_update` is anyway:

```console runnable
$ sed -n "/pub fn add/,+11p" src/capped.rs
    pub fn add(&self, k: usize) -> bool {
        let mut n = self.n.load(SeqCst);
        loop {
            if n + k > self.cap {
                return false;
            }
            match self.n.compare_exchange(n, n + k, SeqCst, SeqCst) {
                Ok(_) => return true,
                Err(seen) => n = seen,
            }
        }
    }
$ cargo clippy --offline --all-targets
    Checking fuzzlab v0.1.0 (/home/learner/lab/fuzzlab)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
$ RUSTFLAGS="--cfg loom" cargo test -q --test capped -- --nocapture

running 1 test
54 interleavings, 5 threads at most
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

`compare_exchange` writes `n + k` only if the current value is still `n`, and hands back what it saw if it isn't, so the loop re-reads and decides again. Both builds are clean, and the model still says 54.

## Model checkers

loom enumerates schedules. A model checker enumerates values: it reasons about every input a function can take, within bounds you set, rather than sampling them. Kani is the one built for Rust: "Kani is an open-source verification tool that uses model checking to analyze Rust programs." It takes proof harnesses, "similar to test harnesses, especially property-based test harnesses", and ends one of three ways: "Since Kani uses model checking, Kani will either prove the property, disprove the property (with a counterexample), or may run out of resources."

Neither Kani nor CBMC, the solver underneath it, is installed here:

```console runnable
$ command -v kani cbmc || echo "neither is installed"
neither is installed
```

Installing Kani means a tool that carries its own nightly toolchain and a C bounded model checker, which is a different weight class from `cargo add`. It is also not a replacement for loom: "There is support for a fair amount of Rust language features, but not all (e.g., concurrency)."

Three tools, three questions. A fuzzer asks whether some input crashes this. loom asks whether some schedule breaks this. A model checker asks whether any input can, and proves it when the answer is no. The first is cheap and finds real bugs today; the last is expensive and worth it for the handful of functions where being wrong is unacceptable — the [[unsafe-rust]] core of a data structure, a length calculation, a parser in a network path.

## The crate, all of it

```console runnable
$ cat Cargo.toml
[package]
name = "fuzzlab"
version = "0.1.0"
edition = "2024"

[dependencies]

[dev-dependencies]
arbitrary = { version = "1.5.0", features = ["derive"] }

[lints.rust]
unexpected_cfgs = { level = "warn", check-cfg = ['cfg(loom)'] }

[target."cfg(loom)".dependencies]
loom = { version = "0.7.2", features = ["checkpoint"] }
```

Four tables. `dev-dependencies` has arbitrary, used by an example. The `cfg(loom)` table has loom, used by the library itself. `lints.rust` tells rustc that `loom` is a cfg this crate sets. The package itself has no dependencies at all.

```console runnable
$ cargo test -q --offline 2>&1 | grep -E "^test result"
test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.05s
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
$ RUSTFLAGS="--cfg loom" cargo test -q --test loom --test capped -- --nocapture 2>&1 | grep -E "interleavings|^test result"
54 interleavings, 5 threads at most
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
27 interleavings
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
$ cargo run -q --offline --bin fuzz
200000 cases, no panic
```

Six test targets in the plain build: the library's four unit tests, the fuzz binary and the example with none, the integration test with one, and the doc tests. Under `--cfg loom`, the two loom files run their models and print their counts. And the fuzzer, which started all this, has nothing left to say.

```console runnable
$ find src tests examples -type f | sort
examples/structured.rs
src/bin/fuzz.rs
src/capped.rs
src/lib.rs
src/sync.rs
tests/capped.rs
tests/loom.rs
tests/threads.rs
```

## Check yourself

```quiz
id: shrinker-stuck
question: "The deletion-only shrinker returned the seven-byte input unchanged. Why?"
options:
  - text: "No single deletion still panicked: removing any byte moves where the walk lands, and the parser then runs out of input and returns `None`"
    correct: true
  - text: "The input was already minimal"
    why: "`[255]` panics and is six bytes shorter. The shrinker couldn't reach it one deletion at a time."
  - text: "`catch_unwind` can't be called from inside the shrinker"
    why: "It is, on every candidate: `panics` is the same function the main loop uses."
explain: "Shrinking is a search, and a search that only takes single steps gets stuck wherever every single step is uphill."
```

```quiz
id: seeded-rng
question: "Why does the harness seed its generator with a constant instead of the clock?"
options:
  - text: "So a run that finds a bug can be repeated: the same seed makes the same inputs in the same order"
    correct: true
  - text: "Because xorshift64 needs an odd seed"
    why: "It needs a non-zero seed. Any non-zero value works, including one from the clock."
  - text: "So the fuzzer explores more inputs"
    why: "The seed doesn't change how many inputs there are, only which ones and in which order."
explain: "A crash you can't reproduce is a rumour. Real fuzzers do the same thing: the seed and the corpus are the reproduction."
```

```quiz
id: catch-unwind-limits
question: "The oracle is `catch_unwind(…).is_err()`. Which bug would this harness miss?"
options:
  - text: "A wrong answer that doesn't panic, a hang, or an abort"
    correct: true
  - text: "An index out of bounds"
    why: "That's the one it found: an index panic unwinds, and `catch_unwind` returns `Err`."
  - text: "A panic inside a called function"
    why: "Unwinding doesn't care which frame started it."
explain: "The oracle decides what counts as a bug. A crash oracle is cheap and finds only crashes; libFuzzer adds sanitizers and a timeout for the rest."
```

```quiz
id: check-cfg-effect
question: "What does the `check-cfg` lint config in `Cargo.toml` change about the build?"
options:
  - text: "Nothing, except that rustc stops warning about `cfg(loom)`: it's a list of names the crate expects"
    correct: true
  - text: "It sets the loom cfg, so the loom tests compile"
    why: "`RUSTFLAGS` sets it. Without that, `#![cfg(loom)]` still compiles the file to nothing."
  - text: "It makes loom a dependency of the normal build"
    why: "The dependency table for `cfg(loom)` does that, and only under that cfg."
explain: "A cfg name that isn't in the list is assumed to be a typo, which is usually the right guess and here isn't."
```

```quiz
id: what-27-means
question: "The fixed two-thread test prints 27 interleavings. What is 27?"
options:
  - text: "The number of times loom ran the closure, one per schedule it decided was worth running"
    correct: true
  - text: "The number of schedules that passed, out of a larger number tried"
    why: "A failing schedule stops the model: the earlier run failed on its first one."
  - text: "A random sample size loom picked"
    why: "loom enumerates. It drops schedules it can prove equivalent to ones it already ran, and runs the rest."
explain: "Three threads and three increments gave 6,225 of them. The count is the size of the model, not a setting."
```

```quiz
id: preemption-bound
question: "`LOOM_MAX_PREEMPTIONS=1` took the three-thread model from 6,225 interleavings to 42. What did that give up?"
options:
  - text: "Any bug that only appears when the scheduler interrupts threads more than once"
    correct: true
  - text: "Nothing: the bound only skips equivalent schedules"
    why: "Equivalent-schedule pruning is always on. The bound drops schedules that are not equivalent to any other."
  - text: "The guarantee that the test is deterministic"
    why: "A bounded model is still enumerated and still repeatable: 42 every time."
explain: "It's a trade you make knowingly. loom's own advice is that a bound of 2 or 3 catches most bugs."
```

```quiz
id: try-update-split
question: "`try_update` compiled in the plain build and failed under `--cfg loom` with E0599. Why?"
options:
  - text: "The two builds use different types: the standard library renamed the method, and loom's atomic still has only the old name"
    correct: true
  - text: "loom's atomics don't support read-modify-write at all"
    why: "The error itself suggests `fetch_update`, and `fetch_add` and `compare_exchange` worked earlier in the lesson."
  - text: "`--cfg loom` turns on a stricter lint level"
    why: "E0599 is a resolution error, not a lint: there is no method with that name on that type."
explain: "Anything you call on a type that comes out of the `sync` module has to exist in both. The compare-and-exchange loop does."
```

```quiz
id: fuzz-vs-loom-vs-kani
question: "A function takes a `&[u8]` and does no threading. Which tool fits?"
options:
  - text: "A fuzzer: the input is bytes already, and a panic is a bug whatever the bytes were"
    correct: true
  - text: "loom, with one thread"
    why: "loom permutes schedules. With one thread there's one schedule, and the bytes are still whatever you passed."
  - text: "Neither: only a property test can take bytes"
    why: "Both can. The fuzzer needs no strategy and no stated property, which is why it's the cheaper first move."
explain: "Match the tool to the thing you can't enumerate: bytes to a fuzzer, schedules to loom, everything within bounds to a model checker."
```

```command
id: run-loom-tests
question: "Run only the integration test file `tests/loom.rs`, with loom's types in play."
accept: ['RUSTFLAGS="--cfg loom" cargo test --test loom']
pattern: '^RUSTFLAGS="--cfg loom" cargo test( -q)? --test loom$'
placeholder: … cargo test --test loom
```

```command
id: bound-the-model
question: "Run the same file with loom checking at most three preemptions."
accept: ['LOOM_MAX_PREEMPTIONS=3 RUSTFLAGS="--cfg loom" cargo test --test loom']
pattern: '^LOOM_MAX_PREEMPTIONS=3 RUSTFLAGS="--cfg loom" cargo test( -q)? --test loom$'
placeholder: … RUSTFLAGS="--cfg loom" cargo test --test loom
```

## Practice

```task
id: the-case-the-fuzzer-finds
title: The case the fuzzer finds
goal: |
  `~/lab/crates/header` reads one header line: a name, a colon and a space, the value, and a carriage return and a line feed at the end. `header` returns the name and the value, or `None` for anything that isn't a header line — it must never panic, whatever bytes it's given. Three tests in `tests/header.rs` pass. `src/bin/fuzz.rs` is the harness from the lesson, pointed at `header`; don't change it.

  Run it with `cargo run --bin fuzz`, read the input it shrinks to, and then:

  - add a test to `tests/header.rs` that gives `header` that input and expects `None`
  - fix `src/lib.rs` so every test passes and the fuzzer runs its 100,000 cases without finding a panic

  The three tests that are there must still pass, and `header` must still return the name and the value for a good line.
hints:
  - "The shrunk input prints as a list of byte values. 58 is a colon, 13 is a carriage return, 10 is a line feed, so `[58, 13, 10]` is the three-byte line that is only a colon and the ending."
  - "Follow the panic: run `cargo test` after adding the test and read the line it names. Two places index without checking — the subtraction that finds the end, and the range that slices the value."
  - "`usize::checked_sub` returns `None` on underflow, and `slice::get` with a range returns `None` when the range is out of bounds. Both work with `?` in a function that returns `Option`."
folder: /home/learner/lab/crates/header
setup: |
  @include shared/fuzzing-and-model-checking.sh
checks:
  - name: every test passes
    run: |
      cd /home/learner/lab/crates/header || exit 1
      if out=$(cargo test --offline -q 2>&1); then echo ok; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|^test result' | head -20; fi
    expect: ok
    timeout: 120
  - name: the fuzzer finds nothing
    run: |
      cd /home/learner/lab/crates/header || exit 1
      w=/var/cache/sy-grade/testing-header
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp /var/cache/sy-grade/testing-header/orig-fuzz.rs src/bin/fuzz.rs
      out=$(CARGO_TARGET_DIR=$w/target cargo run --offline -q --bin fuzz 2>&1)
      case "$out" in
        *"no panic"*) echo ok ;;
        *) printf '%s\n' "$out" | head -10 ;;
      esac
    expect: ok
    timeout: 300
  - name: your test catches the bug
    run: |
      cd /home/learner/lab/crates/header || exit 1
      w=/var/cache/sy-grade/testing-header
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      cp /var/cache/sy-grade/testing-header/orig-lib.rs src/lib.rs
      if CARGO_TARGET_DIR=$w/target cargo test --offline -q --test header >/dev/null 2>&1; then
        echo "The tests pass on the code as it was, so none of them catches the panic the fuzzer found"
      else
        echo ok
      fi
    expect: ok
    timeout: 300
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/header
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/crates/header
  cargo run --bin fuzz
  cat >> tests/header.rs <<'RS'

  #[test]
  fn a_colon_and_the_ending_and_nothing_else() {
      assert_eq!(header(b":\r\n"), None);
  }

  #[test]
  fn a_colon_on_its_own() {
      assert_eq!(header(b":"), None);
  }
  RS
  cat > src/lib.rs <<'RS'
  //! A header line reader: a name, a colon and a space, the value, and a carriage return and a line
  //! feed at the end.

  /// The name and the value in `line`, or `None` if `line` isn't a header line.
  pub fn header(line: &[u8]) -> Option<(&[u8], &[u8])> {
      let colon = line.iter().position(|&b| b == b':')?;
      let end = line.len().checked_sub(2)?;
      if &line[end..] != b"\r\n" {
          return None;
      }
      Some((&line[..colon], line.get(colon + 2..end)?))
  }
  RS
  cargo test
  cargo run --bin fuzz
```

```task
id: the-interleaving-loom-finds
title: The interleaving loom finds
goal: |
  `~/lab/crates/highwater` keeps a high-water mark: `offer` raises the mark when the value offered is higher, `get` reads it. `src/sync.rs` already switches between loom's `AtomicUsize` and the standard library's, and `Cargo.toml` already has loom under `cfg(loom)` and the `check-cfg` lint config. The test in `tests/threads.rs` offers 1 and 2 from two threads a thousand times and passes every time.

  Write `tests/loom.rs`: the same two offers, under `loom::model`, with loom's `Arc` and `thread`. Run it with `RUSTFLAGS="--cfg loom" cargo test --test loom` and watch it fail. Then fix `offer` so it passes, without changing either test.
hints:
  - "Start the file with `#![cfg(loom)]`, so a plain `cargo test` compiles it to nothing. Then `use loom::sync::Arc;` and `use loom::thread;` — the type under test comes from the crate as always."
  - "Everything inside `loom::model(|| { … })` runs once per schedule, so build the `Arc`, spawn the threads and assert inside the closure, not outside it."
  - "The lost update is the load and the store being two steps. One method does both at once, and loom's atomics have it: look for the one whose name says maximum."
folder: /home/learner/lab/crates/highwater
setup: |
  @include shared/fuzzing-and-model-checking.sh
checks:
  - name: the loom test passes
    run: |
      cd /home/learner/lab/crates/highwater || exit 1
      [ -f tests/loom.rs ] || { echo "There's no tests/loom.rs"; exit 1; }
      if out=$(RUSTFLAGS="--cfg loom" cargo test -q --test loom 2>&1); then echo ok; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|^test result' | head -20; fi
    expect: ok
    timeout: 300
  - name: it is a model with two threads
    run: |
      cd /home/learner/lab/crates/highwater || exit 1
      t=$(tr '\n' ' ' < tests/loom.rs)
      case "$t" in
        *"loom::model"*) ;;
        *) echo "tests/loom.rs doesn't call loom::model"; exit 0 ;;
      esac
      n=$(grep -c "thread::spawn" tests/loom.rs)
      if [ "$n" -ge 2 ]; then echo ok; else echo "tests/loom.rs spawns $n threads, not two"; fi
    expect: ok
  - name: it catches the lost update
    run: |
      cd /home/learner/lab/crates/highwater || exit 1
      w=/var/cache/sy-grade/testing-highwater
      mkdir -p $w/copy && rsync -rlpD --checksum --delete --exclude /target ./ $w/copy/ && cd $w/copy || exit 1
      if ! CARGO_TARGET_DIR=$w/target RUSTFLAGS="--cfg loom" cargo test -q --test loom >/dev/null 2>&1; then
        echo "The loom test doesn't pass on your own code, so this check can't tell what it catches"
        exit 1
      fi
      cp /var/cache/sy-grade/testing-highwater/orig-lib.rs src/lib.rs
      if CARGO_TARGET_DIR=$w/target RUSTFLAGS="--cfg loom" cargo test -q --test loom >/dev/null 2>&1; then
        echo "The loom test passes on the load-and-store version of offer, so it doesn't catch the lost update"
      else
        echo ok
      fi
    expect: ok
    timeout: 300
  - name: the thread test still passes, and Clippy and rustfmt are clean
    run: |
      cd /home/learner/lab/crates/highwater || exit 1
      if out=$(cargo test -q 2>&1); then sy-lint /home/learner/lab/crates/highwater; else printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|^test result' | head -20; fi
    expect: ok
    timeout: 180
solution: |
  cd /home/learner/lab/crates/highwater
  cat > tests/loom.rs <<'RS'
  #![cfg(loom)]

  use highwater::HighWater;
  use loom::sync::Arc;
  use loom::thread;

  /// The same two offers, run by loom instead of by the operating system.
  #[test]
  fn the_higher_offer_wins() {
      loom::model(|| {
          let h = Arc::new(HighWater::new());
          let a = {
              let h = h.clone();
              thread::spawn(move || h.offer(1))
          };
          let b = {
              let h = h.clone();
              thread::spawn(move || h.offer(2))
          };
          a.join().unwrap();
          b.join().unwrap();
          assert_eq!(h.get(), 2, "the higher offer was lost");
      });
  }
  RS
  RUSTFLAGS="--cfg loom" cargo test --test loom
  cat > src/lib.rs <<'RS'
  //! A high-water mark: the highest value any thread has offered so far.

  mod sync;

  use crate::sync::AtomicUsize;
  use std::sync::atomic::Ordering::SeqCst;

  /// The highest value offered so far.
  pub struct HighWater {
      n: AtomicUsize,
  }

  impl Default for HighWater {
      fn default() -> Self {
          Self::new()
      }
  }

  impl HighWater {
      /// A mark of 0.
      pub fn new() -> Self {
          Self {
              n: AtomicUsize::new(0),
          }
      }

      /// Offers `v`: the mark becomes `v` if `v` is higher than the mark.
      pub fn offer(&self, v: usize) {
          self.n.fetch_max(v, SeqCst);
      }

      /// The mark now.
      pub fn get(&self) -> usize {
          self.n.load(SeqCst)
      }
  }
  RS
  RUSTFLAGS="--cfg loom" cargo test --test loom
  cargo test
```
