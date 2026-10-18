---
id: build-configuration
title: "Build configuration"
summary: "The same code can run ten times faster, or come out a quarter smaller, with different build settings. This lesson builds one word counter with each setting and measures size, instructions and time: dev against release, the flags Cargo passes to rustc, every `opt-level`, codegen units and the four kinds of LTO, `panic = \"abort\"`, stripped symbols, custom profiles, `-C target-cpu=native`, and profile-guided optimization with `llvm-profdata`."
minutes: 45
objectives:
  - "Explain what a Cargo profile is, find the settings of `dev` and `release`, and see them as rustc flags with `cargo build -v`"
  - "Measure a build's size, instruction count and run time, and compare `opt-level` 0 to 3, `\"s\"` and `\"z\"`"
  - "Set `codegen-units`, `lto`, `panic = \"abort\"` and `strip` in `[profile.release]`, and say what each costs and gains"
  - "Define custom profiles with `inherits`, build them with `--profile`, and override settings with `CARGO_PROFILE_*` variables"
  - "Build for the host CPU with `-C target-cpu=native`, and run the four steps of profile-guided optimization"
sources:
  - title: "The Rust Performance Book: Build Configuration"
    url: https://nnethercote.github.io/perf-book/build-configuration.html
  - title: "The Cargo Book: Profiles"
    url: https://doc.rust-lang.org/cargo/reference/profiles.html
  - title: "The Cargo Book: Configuration, the [profile] table"
    url: https://doc.rust-lang.org/cargo/reference/config.html#profile
  - title: "The rustc book: Codegen Options"
    url: https://doc.rust-lang.org/rustc/codegen-options/index.html
  - title: "The rustc book: Profile-guided Optimization"
    url: https://doc.rust-lang.org/rustc/profile-guided-optimization.html
resources:
  - title: "cargo-wizard"
    url: https://github.com/Kobzol/cargo-wizard
    kind: tool
    note: "Asks what to optimize for, fast runtime, small binary or fast compiles, and writes the matching profile settings."
  - title: "min-sized-rust"
    url: https://github.com/johnthagen/min-sized-rust
    kind: guide
    note: "Every known way to make a Rust binary smaller, from the profile settings in this lesson to rebuilding the standard library."
  - title: "cargo-pgo"
    url: https://github.com/Kobzol/cargo-pgo
    kind: tool
    note: "Runs the profile-guided optimization steps for you: build instrumented, run, merge, rebuild, and BOLT on top."
---
## Same code, other settings

The Rust Performance Book opens its chapter on builds with this: "You can drastically change the performance of a Rust program without changing its code, just by changing its build configuration." Each setting trades something: compile time for speed, speed for size, debuggability for both. And the chapter adds that "performance-related choices (which is most of them) should be validated with benchmarking." So this lesson builds one program with each setting and measures every build.

## A word counter

`~/lab/tally` makes up a text of a million words, counts each word, and prints the three most common:

```console runnable
$ cargo new tally
    Creating binary (application) `tally` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
//! Counts the words in a generated text and prints the three most common.

use std::collections::BTreeMap;
use std::env;
use std::time::Instant;

const WORDS: [&str; 16] = [
    "the", "Rust", "compiler", "and", "Cargo", "build", "a", "program,", "fast", "or", "small;",
    "profile", "settings", "change", "THE", "code.",
];

/// A text of `n` words from `WORDS`, picked by a xorshift sequence: the same text every run.
fn text(n: usize) -> String {
    let mut x: u64 = 0x2545_f491_4f6c_dd1d;
    let mut out = String::new();
    for _ in 0..n {
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        // Small indexes come up more often, as common words do.
        let i = ((x % 16) * (x / 16 % 16) / 16) as usize;
        out.push_str(WORDS[i]);
        out.push(' ');
    }
    out
}

/// Each word's count, after trimming punctuation and lowercasing.
fn count_words(text: &str) -> BTreeMap<String, usize> {
    let mut counts = BTreeMap::new();
    for word in text.split_ascii_whitespace() {
        let word = word
            .trim_matches(|c: char| !c.is_alphanumeric())
            .to_lowercase();
        *counts.entry(word).or_insert(0) += 1;
    }
    counts
}

fn main() {
    let n = env::args()
        .nth(1)
        .map(|a| a.parse().expect("the word count must be a number"))
        .unwrap_or(1_000_000);
    let start = Instant::now();
    let counts = count_words(&text(n));
    let mut top: Vec<_> = counts.into_iter().collect();
    top.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
    for (word, count) in top.iter().take(3) {
        println!("{word} {count}");
    }
    eprintln!("took {:.1?}", start.elapsed());
}
$ cargo run -q
the 301290
rust 139990
compiler 105216
took 391.1ms
$ cargo run -q -- 20
the 7
and 3
cargo 2
took 20.6µs
```

- `WORDS` is the vocabulary, 16 words, some with punctuation or capitals, so that counting has work to do.
- `text(n)` picks `n` of them with xorshift, a pseudo-random sequence: three shifts and XORs turn `x` into the next number. The starting value is fixed, so every run builds the same text, and every build gets the same work.
  - `(x % 16) * (x / 16 % 16) / 16` multiplies two numbers from 0 to 15 and divides by 16, which gives small indexes more often than large ones: `the` comes up often, `code.` rarely.
- `count_words` splits on whitespace with `split_ascii_whitespace`, trims everything that isn't a letter or digit from both ends of each word with `trim_matches`, lowercases it, and adds one to its count in a `BTreeMap`. A `BTreeMap` keeps its keys sorted, and unlike a `HashMap` it hashes nothing, so it does exactly the same work on every run, which makes the measurements comparable.
  - `to_lowercase` returns a new `String` for every word: a million small allocations. [[collections]] covered `entry` and `or_insert`.
- `main` takes the word count from the first argument. `expect` panics with a message when the argument isn't a number, which a later section uses. The default is 1,000,000.
- `Instant::now()` and `start.elapsed()` time the work, and `eprintln!` prints that to stderr, so stdout holds only the answer.
- `sort_by` orders by count, highest first, and by word when two counts are equal, so the output never depends on the map's order.
- `cargo run -q` builds with the `dev` profile and runs: `the` 301,290 times, then `rust` and `compiler`. `THE` and `the` counted as one word, and so did `Rust` and `rust`. `took 391.1ms`.
- `cargo run -q -- 20` counts 20 words: `took 20.6µs`.

## Dev and release, measured

`cargo build --release` builds with the `release` profile, into `target/release`:

```console runnable
$ cargo build --release
   Compiling tally v0.1.0 (/home/learner/lab/tally)
    Finished `release` profile [optimized] target(s) in 0.14s
$ ./target/release/tally
the 301290
rust 139990
compiler 105216
took 38.1ms
$ ls -l target/debug/tally target/release/tally
-rwxr-xr-x 2 learner learner 5437320 Oct 15 17:10 target/debug/tally
-rwxr-xr-x 2 learner learner  550120 Oct 15 17:10 target/release/tally
$ cat measure.sh
#!/bin/sh
# measure.sh BINARY: its size, the instructions one run executes, and the fastest of five runs
size=$(stat -c %s "$1")
instructions=$(valgrind --tool=cachegrind --cache-sim=no --cachegrind-out-file=/dev/null "$1" 2>&1 >/dev/null |
  awk '/I *refs/ { print $NF }')
fastest=$(for i in 1 2 3 4 5; do "$1" 2>&1 >/dev/null; done | sed 's/took //' | sort -n | head -n 1)
echo "$size bytes, $instructions instructions, fastest $fastest"
$ chmod +x measure.sh
$ ./measure.sh target/debug/tally
5437320 bytes, 4,574,420,921 instructions, fastest 392.4ms
$ ./measure.sh target/release/tally
550120 bytes, 641,103,301 instructions, fastest 37.9ms
```

- The release build of the same code takes 38.1 ms, against 391.1 ms for the dev build.
- `ls -l`: the dev binary is 5,437,320 bytes, the release one 550,120. Most of the difference is debug info, which the dev profile generates and the release profile doesn't.
- `measure.sh` measures a binary three ways, and the rest of this lesson uses it on every build:
  - `stat -c %s` prints the file's size in bytes.
  - `valgrind --tool=cachegrind` runs the program on a simulated CPU that counts every instruction it executes. `--cache-sim=no` turns off cachegrind's cache simulation, which isn't needed for a count. `--cachegrind-out-file=/dev/null` throws away its per-function report.
  - `2>&1 >/dev/null`, in that order, sends the program's stderr, which is where valgrind writes its summary, into the pipe, and its stdout to `/dev/null`. `awk` picks the `I refs` line, valgrind's name for instructions executed, and prints its last field, the number.
  - The `for` loop runs the binary five times. Each run prints `took …` on stderr. `sed` drops the word `took`, `sort -n` sorts by the number, and `head -n 1` keeps the fastest.
- Why three measures: the size is what you ship. Time is what users wait for, and it varies from run to run, so the fastest of five is the run least disturbed by other work. The instruction count doesn't vary: the same binary on the same input executes the same instructions every time. The Performance Book suggests such counts because wall time "can suffer from high variance". Fewer instructions usually means faster, but not always, because a cache miss or a mispredicted branch can cost more than many instructions.
- The dev build executes 4,574,420,921 instructions and takes 392.4 ms. The release build executes 641,103,301 and takes 37.9 ms: 7 times fewer instructions, 10 times less time. The Performance Book: "10-100x speedups over dev builds are common!"
- Valgrind runs the program many times slower than normal, so the times come from the five plain runs, not the valgrind one.

## Profiles, and the flags they become

The Cargo book: "Profiles provide a way to alter the compiler settings, influencing things like optimizations and debugging symbols." `dev` and `release` are two of the built-in profiles, and Cargo turns each setting into a flag for rustc. `cargo build -v` prints the rustc commands it runs, and `grep -o` picks out the `-C` flags:

```console runnable
$ touch src/main.rs && cargo build -v 2>&1 | grep 'Running' | grep -o -E -- '-C [^ ]+'
-C embed-bitcode=no
-C debuginfo=2
-C metadata=35040360f66ace7d
-C extra-filename=-ffed759c313a337a
-C incremental=/home/learner/lab/tally/target/debug/incremental
$ touch src/main.rs && cargo build --release -v 2>&1 | grep 'Running' | grep -o -E -- '-C [^ ]+'
-C opt-level=3
-C embed-bitcode=no
-C metadata=2550c3ac7189db0c
-C extra-filename=-6835661ba153a076
-C strip=debuginfo
```

- `touch src/main.rs` makes the file look changed, so that Cargo runs rustc again, and prints the command.
- The dev build:
  - No `-C opt-level`: rustc's default is 0, no optimization, which is what `dev` wants.
  - `-C debuginfo=2`: full debug info, from `debug = true`. That's the size.
  - `-C embed-bitcode=no`: no LLVM bitcode in the compiled files. The rustc book: "LLVM bitcode is required when rustc is performing link-time optimization (LTO)", and "Cargo uses -C embed-bitcode=no whenever possible."
  - `-C metadata` and `-C extra-filename`: hashes Cargo computes from the crate and its settings. The first goes into every symbol name, the second into the file names, so builds of the same crate with different settings never collide.
  - `-C incremental=…/target/debug/incremental`: the folder for incremental compilation, which saves work between builds so that a small change recompiles fast.
- The release build: `-C opt-level=3`, and no `-C debuginfo`, so none. No `-C incremental`: the rustc book says incremental compilation "inhibits certain optimizations … and is therefore not recommended for release builds."
- `-C strip=debuginfo` in the release build is a setting nobody wrote. Cargo adds it when a profile has no debug info, to remove the debug info that came with the precompiled standard library. The Performance Book: "debug info for the standard library has been stripped automatically in release builds since Rust 1.77."

The Cargo book lists every setting of the two profiles. For `release`:

```toml
[profile.release]
opt-level = 3
debug = false
split-debuginfo = '...'  # Platform-specific.
strip = "none"
debug-assertions = false
overflow-checks = false
lto = false
panic = 'unwind'
incremental = false
codegen-units = 16
rpath = false
```

`dev` differs in `opt-level = 0`, `debug = true`, `debug-assertions = true`, `overflow-checks = true`, `incremental = true` and `codegen-units = 256`. A setting that matches rustc's own default, such as `codegen-units = 16` for a build that isn't incremental, isn't passed at all, which is why it didn't show.

Settings go in `Cargo.toml`, under `[profile.release]` or `[profile.dev]`, and only the workspace root's `Cargo.toml` counts. The Cargo book: "Profile settings defined in dependencies will be ignored." They can also come from the environment, without touching the file: the Cargo book's configuration chapter names a variable for each, `CARGO_PROFILE_<name>_OPT_LEVEL` for `opt-level` and so on. And the profiles chapter: "Specifying a profile in a config file or environment variable will override the settings from Cargo.toml." The next sections use that to try one setting at a time.

## opt-level

`opt-level` sets how hard rustc optimizes. The Cargo book's list:

- `0`: no optimizations
- `1`: basic optimizations
- `2`: some optimizations
- `3`: all optimizations
- `"s"`: optimize for binary size
- `"z"`: optimize for binary size, but also turn off loop vectorization

`CARGO_PROFILE_RELEASE_OPT_LEVEL` sets it for the release profile, one build at a time:

```console runnable
$ CARGO_PROFILE_RELEASE_OPT_LEVEL=0 cargo build -q --release && ./measure.sh target/release/tally
598792 bytes, 2,947,475,837 instructions, fastest 275.9ms
$ CARGO_PROFILE_RELEASE_OPT_LEVEL=1 cargo build -q --release && ./measure.sh target/release/tally
551992 bytes, 715,591,780 instructions, fastest 42.8ms
$ CARGO_PROFILE_RELEASE_OPT_LEVEL=2 cargo build -q --release && ./measure.sh target/release/tally
550128 bytes, 641,103,540 instructions, fastest 38.6ms
$ CARGO_PROFILE_RELEASE_OPT_LEVEL=3 cargo build -q --release && ./measure.sh target/release/tally
550120 bytes, 641,103,280 instructions, fastest 38.0ms
$ CARGO_PROFILE_RELEASE_OPT_LEVEL=s cargo build -q --release && ./measure.sh target/release/tally
552952 bytes, 695,939,147 instructions, fastest 41.6ms
$ CARGO_PROFILE_RELEASE_OPT_LEVEL=z cargo build -q --release && ./measure.sh target/release/tally
557416 bytes, 768,194,854 instructions, fastest 44.3ms
```

| opt-level | Size | Instructions | Fastest |
| --- | --- | --- | --- |
| 0 | 598,792 | 2,947,475,837 | 275.9 ms |
| 1 | 551,992 | 715,591,780 | 42.8 ms |
| 2 | 550,128 | 641,103,540 | 38.6 ms |
| 3 | 550,120 | 641,103,280 | 38.0 ms |
| `"s"` | 552,952 | 695,939,147 | 41.6 ms |
| `"z"` | 557,416 | 768,194,854 | 44.3 ms |

- `0` is unoptimized, like `dev`, and yet executes 2.9 billion instructions where `dev` executed 4.6 billion. The rest of the release profile still applies. Turning `dev`'s settings off one at a time, in a dev build, shows where the other 1.6 billion go:
  - `overflow-checks = false`: 29 million fewer. An overflow check is a comparison and a branch after an addition or a multiplication, and this program does little arithmetic.
  - `debug-assertions = false`: 754 million fewer. Debug assertions also turn on the standard library's checks of what its `unsafe` operations require, in the generic code compiled into this crate: that `copy_nonoverlapping` gets two regions that don't overlap, that `Vec::set_len` stays within the capacity. The LLVM code for this crate calls such a check 262 times with debug assertions, 18 without.
  - `debug = false`: 844 million fewer. With full debug info, rustc gives every variable its own place on the stack, where a debugger can find it: the LLVM code for this crate has 2,316 stack slots with debug info and 661 without. At opt-level 0, nothing removes the copies in and out of them. With optimizations on, debug info doesn't change the code, as the `profiling` profile below shows.
- `1` gets most of the way: 716 million instructions, 42.8 ms.
- `2` and `3` produced nearly the same code for this program. That's normal: level 3 adds optimizations that only some code benefits from.
- `"s"` and `"z"`, for size, made the binary larger and slower. The Cargo book warns about exactly this: "There may be surprising results, such as level 3 being slower than 2, or the "s" and "z" levels not being necessarily smaller."
- Why the size hardly moves: most of the binary is the standard library, which comes precompiled and isn't rebuilt. `opt-level` applies to this crate and to the generic code instantiated in it, such as `BTreeMap<String, usize>` and the sort. LTO, next, is what reaches into the standard library.

## Codegen units and LTO

rustc splits a crate into codegen units, pieces that LLVM optimizes in parallel. The rustc book: "Increasing parallelism may speed up compile times, but may also produce slower code. Setting this to 1 may improve the performance of generated code, but may be slower to compile." LLVM can't inline a function from one unit into another.

Link-time optimization, LTO, goes further, and optimizes code across crates when the program is linked. The Cargo book's options for `lto`:

- `false`, the default: "Performs “thin local LTO” which performs “thin” LTO on the local crate only across its codegen units."
- `"thin"`: "This is similar to “fat”, but takes substantially less time to run while still achieving performance gains similar to “fat”."
- `true` or `"fat"`: "Performs “fat” LTO which attempts to perform optimizations across all crates within the dependency graph."
- `"off"`: no LTO at all.

Each build below prints its `Finished` line, with the compile time:

```console runnable
$ cargo build --release 2>&1 | tail -n 1 && ./measure.sh target/release/tally
    Finished `release` profile [optimized] target(s) in 0.00s
550120 bytes, 641,103,280 instructions, fastest 37.8ms
$ CARGO_PROFILE_RELEASE_CODEGEN_UNITS=1 cargo build --release 2>&1 | tail -n 1 && ./measure.sh target/release/tally
    Finished `release` profile [optimized] target(s) in 0.20s
548104 bytes, 590,890,388 instructions, fastest 36.3ms
$ CARGO_PROFILE_RELEASE_LTO=thin cargo build --release 2>&1 | tail -n 1 && ./measure.sh target/release/tally
    Finished `release` profile [optimized] target(s) in 1.04s
544872 bytes, 627,102,481 instructions, fastest 36.4ms
$ CARGO_PROFILE_RELEASE_LTO=fat cargo build --release 2>&1 | tail -n 1 && ./measure.sh target/release/tally
    Finished `release` profile [optimized] target(s) in 1.28s
449368 bytes, 562,861,298 instructions, fastest 34.0ms
$ CARGO_PROFILE_RELEASE_LTO=fat CARGO_PROFILE_RELEASE_CODEGEN_UNITS=1 cargo build --release 2>&1 | tail -n 1 && ./measure.sh target/release/tally
    Finished `release` profile [optimized] target(s) in 1.31s
449056 bytes, 574,047,577 instructions, fastest 34.1ms
$ CARGO_PROFILE_RELEASE_LTO=off cargo build --release 2>&1 | tail -n 1 && ./measure.sh target/release/tally
    Finished `release` profile [optimized] target(s) in 0.12s
553888 bytes, 688,104,197 instructions, fastest 40.9ms
```

| Settings | Compile | Size | Instructions | Fastest |
| --- | --- | --- | --- | --- |
| 16 units, `lto = false` | built already | 550,120 | 641,103,280 | 37.8 ms |
| `codegen-units = 1` | 0.20 s | 548,104 | 590,890,388 | 36.3 ms |
| `lto = "thin"` | 1.04 s | 544,872 | 627,102,481 | 36.4 ms |
| `lto = "fat"` | 1.28 s | 449,368 | 562,861,298 | 34.0 ms |
| `lto = "fat"`, 1 unit | 1.31 s | 449,056 | 574,047,577 | 34.1 ms |
| `lto = "off"` | 0.12 s | 553,888 | 688,104,197 | 40.9 ms |

- The first build did nothing, `0.00s`: the `opt-level = 3` build had left exactly this binary.
- One codegen unit: 8% fewer instructions, for almost no compile time, because this crate is small.
- Fat LTO: 12% fewer instructions, and the binary lost 100 KB, almost a fifth. The standard library takes part: the rustc book says "Rust’s standard library ships with embedded bitcode since users link to it both with and without LTO." So LLVM optimizes the program and the parts of the standard library it uses as one, and drops the code nothing calls. The cost: every build now takes 1.3 seconds instead of 0.14, because the standard library goes through LLVM again. In a large program, that's minutes.
- Fat LTO with one codegen unit executed more instructions than fat LTO alone, 574 million against 563 million, and ran just as fast. Two settings that each help don't always add up, which is why the Performance Book says to "Benchmark all changes, one at a time".
- `lto = "off"` is the worst: 688 million instructions. Thin local LTO, the default, is worth keeping. `false` and `"off"` differ, which is easy to miss.

## panic = "abort"

When a program panics, Rust unwinds by default: it walks back up the stack, running each value's `drop`, until the thread ends. `panic = "abort"` ends the process at once instead:

```console runnable
$ cargo build -q --release && ./target/release/tally many; echo "exit status $?"

thread 'main' (29485) panicked at src/main.rs:43:28:
the word count must be a number: ParseIntError { kind: InvalidDigit }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
exit status 101
$ printf '\n[profile.release]\ncodegen-units = 1\nlto = "fat"\npanic = "abort"\n' >> Cargo.toml && tail -n 4 Cargo.toml
[profile.release]
codegen-units = 1
lto = "fat"
panic = "abort"
$ cargo build -q --release && ./target/release/tally many; echo "exit status $?"

thread 'main' (29506) panicked at src/main.rs:43:28:
the word count must be a number: ParseIntError { kind: InvalidDigit }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
Aborted
exit status 134
$ ./measure.sh target/release/tally
446704 bytes, 571,151,255 instructions, fastest 34.2ms
```

- `tally many` panics in `expect`: `many` isn't a number. The message names the thread, `main`, with its ID in parentheses, the place, `src/main.rs:43:28`, and the `expect` message with the error.
- With unwinding, the program exits with status 101, Rust's status for a panic.
- `[profile.release]` now has three settings: one codegen unit, fat LTO, and `panic = "abort"`. The Performance Book suggests these three for speed. One codegen unit made no difference on top of fat LTO above, which is worth knowing, and they stay together here because the next sections build on this profile.
- With `abort`, the same message prints, because the panic hook runs before the abort. Then `Aborted`, which the shell prints when a program is killed by `SIGABRT`, and exit status 134: 128 plus 6, the signal's number.
- No `drop` runs, and no other thread survives: the whole process ends. The Performance Book: "If you do not need to unwind on panic, e.g. because your program doesn’t use catch_unwind, you can tell the compiler to simply abort on panic."
- The binary is 2,352 bytes smaller than with fat LTO and one unit, and executes about 3 million fewer instructions. Without unwinding, the code no longer needs the cleanup paths that unwinding runs.
- The Cargo book: "Tests, benchmarks, build scripts, and proc macros ignore the panic setting." The test harness needs unwinding to report a failed test and go on to the next.

## Stripping symbols

A binary's symbol table names its functions. Backtraces and profilers use it, and the program doesn't need it to run:

```console runnable
$ nm target/release/tally | wc -l
737
$ RUST_BACKTRACE=1 ./target/release/tally many 2>&1 | head -n 8

thread 'main' (29530) panicked at src/main.rs:43:28:
the word count must be a number: ParseIntError { kind: InvalidDigit }
stack backtrace:
   0: __rustc::rust_begin_unwind
   1: core::panicking::panic_fmt
   2: core::result::unwrap_failed
   3: tally::main
Aborted
$ CARGO_PROFILE_RELEASE_STRIP=symbols cargo build -q --release && nm target/release/tally; ./measure.sh target/release/tally
nm: target/release/tally: no symbols
332632 bytes, 571,155,716 instructions, fastest 34.9ms
$ RUST_BACKTRACE=1 ./target/release/tally many 2>&1 | head -n 8

thread 'main' (29572) panicked at src/main.rs:43:28:
the word count must be a number: ParseIntError { kind: InvalidDigit }
stack backtrace:
note: Some details are omitted, run with `RUST_BACKTRACE=full` for a verbose backtrace.
Aborted
```

- `nm` lists the symbols: 737 of them.
- `RUST_BACKTRACE=1` prints the stack when the program panics. The frames have names, `core::result::unwrap_failed` and `tally::main`, from the symbol table. No file names or line numbers: there's no debug info.
- `strip = "symbols"`, set through `CARGO_PROFILE_RELEASE_STRIP`, removes the symbol table: `nm` finds `no symbols`. The binary is 332,632 bytes, a quarter smaller, and executes about the same number of instructions.
- The backtrace is now empty: `stack backtrace:` and a note, and not one frame. The rustc book on `symbols`: "Programs which may be combined with others, such as CLI pipelines and developer tooling, or even anything which wants crash-reporting, should usually avoid -Cstrip=symbols."

## Custom profiles

A program can have more than two kinds of build. A custom profile takes another's settings and changes a few. From the Cargo book: "When defining a custom profile, you must specify the inherits key to specify which profile the custom profile inherits settings from when the setting is not specified."

```console runnable
$ printf '\n[profile.small]\ninherits = "release"\nopt-level = "z"\nstrip = "symbols"\n\n[profile.profiling]\ninherits = "release"\ndebug = "line-tables-only"\n' >> Cargo.toml && sed -n '/^\[profile/,$p' Cargo.toml
[profile.release]
codegen-units = 1
lto = "fat"
panic = "abort"

[profile.small]
inherits = "release"
opt-level = "z"
strip = "symbols"

[profile.profiling]
inherits = "release"
debug = "line-tables-only"
$ cargo build -q --release && cargo build -q --profile small && cargo build -q --profile profiling && ls target
CACHEDIR.TAG
debug
profiling
release
small
$ ./measure.sh target/release/tally && ./measure.sh target/small/tally && ./measure.sh target/profiling/tally
446704 bytes, 571,151,255 instructions, fastest 34.4ms
332632 bytes, 670,363,437 instructions, fastest 39.5ms
2264840 bytes, 571,151,281 instructions, fastest 34.3ms
$ RUST_BACKTRACE=1 ./target/profiling/tally many 2>&1 | head -n 14

thread 'main' (29674) panicked at src/main.rs:43:28:
the word count must be a number: ParseIntError { kind: InvalidDigit }
stack backtrace:
   0: __rustc::rust_begin_unwind
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/std/src/panicking.rs:679:5
   1: core::panicking::panic_fmt
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/panicking.rs:80:14
   2: core::result::unwrap_failed
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/result.rs:1871:5
   3: expect<usize, core::num::error::ParseIntError>
             at /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/result.rs:1184:23
   4: {closure#0}
             at ./src/main.rs:43:28
Aborted
$ touch src/main.rs && cargo build --profile small -v 2>&1 | grep 'Running' | grep -o -E -- '-C (opt-level|codegen-units|lto|panic|strip|debuginfo)[^ ]*'
-C opt-level=z
-C panic=abort
-C lto=fat
-C codegen-units=1
-C strip=symbols
```

- `[profile.small]` inherits `release`, so it has one codegen unit, fat LTO and `abort`, and adds `opt-level = "z"` and `strip = "symbols"`.
- `[profile.profiling]` inherits `release` and adds `debug = "line-tables-only"`. The Cargo book: "Generates the minimal amount of debug info for backtraces with filename/line number info, but not anything else". It's the profile for the profiling lesson, where a profiler has to map instructions back to lines.
- `cargo build --profile small` builds one. The Cargo book: "The output for each profile will be placed in a directory of the same name as the profile in the target directory." `ls target`: `debug` for `dev`, then `release`, `small` and `profiling`. `CACHEDIR.TAG` tells backup tools that the folder is a cache.
- The three, measured:
  - `release`: 446,704 bytes, 571 million instructions, 34.4 ms.
  - `small`: 332,632 bytes, exactly the size of the stripped release build above. `"z"` saved nothing on top of `strip`, and costs 17% more instructions and 15% more time. For this program, `strip = "symbols"` on its own is the better way to a small binary.
  - `profiling`: 2,264,840 bytes of line tables, and 571 million instructions, the same code as `release`. Debug info is extra data beside the code, not different code.
- The `profiling` build's backtrace has a file and line under each frame:
  - `at /rustc/<hash>/library/std/src/panicking.rs:679:5`: the precompiled standard library's paths name the commit it was built from, `/rustc/` and its hash.
  - `expect<usize, core::num::error::ParseIntError>` points into `~/.rustup`, at the toolchain's copy of the standard library's source, because `expect` is generic and was compiled into this crate.
  - `{closure#0}` at `./src/main.rs:43:28` is the closure passed to `map` in `main`, and column 28 is `expect`.
  - These two have no path before their names: they are inlined. The optimizer put their code inside `main`, and the line tables still record where it came from, so the backtrace can list them as frames of their own.
- `cargo build --profile small -v` shows the flags: `opt-level=z` and `strip=symbols` from `small`, and `panic=abort`, `lto=fat` and `codegen-units=1` inherited from `release`. Fat LTO is the flag `-C lto=fat`.

## Building for this CPU

Every CPU family has optional instructions: AES encryption, CRC checksums, wider vector operations. By default, rustc uses only the ones every CPU of the target has, so the binary runs on all of them. The Performance Book: "If you do not care about the compatibility of your binary on older (or other types of) processors, you can tell the compiler to generate the newest (and potentially fastest) instructions specific to a certain CPU architecture".

```console runnable
$ rustc --print cfg > /var/tmp/base.cfg && rustc --print cfg -C target-cpu=native | diff /var/tmp/base.cfg -
7a8,10
> target_feature="aes"
> target_feature="crc"
> target_feature="lse"
8a12,13
> target_feature="sha2"
> target_feature="sha3"
$ rustc --print target-cpus | head -n 3
Available CPUs for this target:
    native          - Select the CPU of the current host (currently generic).
    a64fx
$ RUSTFLAGS='-C target-cpu=native' cargo build -q --release && ./measure.sh target/release/tally
446824 bytes, 571,151,213 instructions, fastest 35.1ms
$ cargo build --release 2>&1 | tail -n 2
   Compiling tally v0.1.0 (/home/learner/lab/tally)
    Finished `release` profile [optimized] target(s) in 1.29s
```

- `rustc --print cfg -C target-cpu=native` lists the features of this machine's CPU, and `diff` compares them with the default. Five more: `aes` and `sha2` and `sha3`, for encryption and hashing; `crc`, for checksums; and `lse`, ARM's single-instruction atomic operations. The Performance Book suggests this comparison: "compare the output of rustc --print cfg and rustc --print cfg -C target-cpu=native to see if the CPU features are being detected correctly in the latter case."
- `rustc --print target-cpus` lists the CPUs rustc knows for this target. `native` is `currently generic` here: the sandbox's virtual machine doesn't report a CPU model, only its features.
- `RUSTFLAGS='-C target-cpu=native'` passes the flag to every rustc that Cargo runs. The result: 571,151,213 instructions against 571,151,255. No difference. Nothing in this program encrypts or computes CRCs, and the gains, when there are some, come from loops the compiler can turn into vector instructions.
- `cargo build --release` without the variable rebuilds the crate: Cargo noticed the flags changed. To set them for a project, `.cargo/config.toml` takes `[build]` with `rustflags = ["-C", "target-cpu=native"]`.
- A binary built this way can fail with an illegal instruction on a CPU without those features. It suits a program built and run on the same machine, not one you distribute.

## Profile-guided optimization

The optimizer guesses which branches are likely and which functions are hot. Profile-guided optimization, PGO, replaces the guesses with measurements. The rustc book lists four steps:

- "Compile the program with instrumentation enabled (e.g. rustc -Cprofile-generate=/tmp/pgo-data main.rs)"
- "Run the instrumented program (e.g. ./main) which generates a default_<id>.profraw file"
- "Convert the .profraw file into a .profdata file using LLVM’s llvm-profdata tool"
- "Compile the program again, this time making use of the profiling data (for example rustc -Cprofile-use=merged.profdata main.rs)"

```console runnable
$ ls ~/.rustup/toolchains/*/lib/rustlib/*/bin
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/aarch64-unknown-linux-gnu/bin:
gcc-ld
llc
llvm-ar
llvm-as
llvm-cov
llvm-dis
llvm-link
llvm-nm
llvm-objcopy
llvm-objdump
llvm-profdata
llvm-readobj
llvm-size
llvm-strip
opt
rust-lld
rust-objcopy
wasm-component-ld

/home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/aarch64-unknown-linux-gnu/bin:
gcc-ld
rust-lld
rust-objcopy
wasm-component-ld
$ rm -rf $PWD/pgo-data && RUSTFLAGS="-Cprofile-generate=$PWD/pgo-data" cargo build --release --target aarch64-unknown-linux-gnu 2>&1 | tail -n 2
   Compiling tally v0.1.0 (/home/learner/lab/tally)
    Finished `release` profile [optimized] target(s) in 1.33s
$ ./target/aarch64-unknown-linux-gnu/release/tally && ./target/aarch64-unknown-linux-gnu/release/tally 200000 && ls -l pgo-data
the 301290
rust 139990
compiler 105216
took 60.2ms
the 60303
rust 28214
compiler 20875
took 12.7ms
total 8
-rw-r--r-- 1 learner learner 6248 Oct 15 17:11 default_462578512275216398_0.profraw
$ ~/.rustup/toolchains/*/lib/rustlib/*/bin/llvm-profdata merge -o $PWD/pgo-data/merged.profdata $PWD/pgo-data && ls -l pgo-data
total 20
-rw-r--r-- 1 learner learner 6248 Oct 15 17:11 default_462578512275216398_0.profraw
-rw-r--r-- 1 learner learner 9360 Oct 15 17:11 merged.profdata
$ ~/.rustup/toolchains/*/lib/rustlib/*/bin/llvm-profdata show --topn=3 pgo-data/merged.profdata | tail -n 5
Total count: 50215803
Top 3 functions with the largest internal block counts: 
  _RNvCs79Gv2O5M9l8_5tally4main, max count = 6480056
  tally.535a5738ac6ce9d4-cgu.0;_RINvNtNtNtNtCslpfLnFkgLmC_4core5slice4sort6shared9smallsort11insert_tailTNtNtCscoGKTY0KSTf_5alloc6string6StringjENCINvMNtB1d_5sliceSB18_7sort_byNCNvCs79Gv2O5M9l8_5tally4mains_0E0EB2m_, max count = 76
  tally.535a5738ac6ce9d4-cgu.0;_RINvNvMs2_NtCscoGKTY0KSTf_5alloc7raw_vecINtB8_11RawVecInnerpE7reserve21do_reserve_and_handleNtNtBa_5alloc6GlobalECs79Gv2O5M9l8_5tally, max count = 40
$ RUSTFLAGS="-Cprofile-use=$PWD/pgo-data/merged.profdata -Cllvm-args=-pgo-warn-missing-function" cargo build --release --target aarch64-unknown-linux-gnu 2>&1 | tail -n 2
   Compiling tally v0.1.0 (/home/learner/lab/tally)
    Finished `release` profile [optimized] target(s) in 1.39s
$ ./measure.sh target/release/tally && ./measure.sh target/aarch64-unknown-linux-gnu/release/tally
446704 bytes, 571,151,255 instructions, fastest 35.3ms
437856 bytes, 555,836,573 instructions, fastest 33.7ms
```

- `llvm-profdata` comes with the `llvm-tools` component of rustup, which isn't on `PATH`. The rustc book: "the tool can be found in: ~/.rustup/toolchains/<toolchain>/lib/rustlib/<target-triple>/bin/". The sandbox has it for the 1.99.0 toolchain. The nightly toolchain installed beside it doesn't.
- Step 1: `RUSTFLAGS="-Cprofile-generate=$PWD/pgo-data"` builds a binary with counters in it.
  - `$PWD` makes the path absolute. The rustc book recommends that, because "Cargo can invoke rustc with varying working directories".
  - `--target aarch64-unknown-linux-gnu`, the host's own target, "prevents the RUSTFLAGS arguments to be passed to Cargo build scripts", says the rustc book, and puts the build in `target/aarch64-unknown-linux-gnu/release`, apart from the normal one.
  - `rm -rf` first removes data from earlier runs, which would mix with the new data.
- Step 2: two runs, a million words and 200,000. The counters make the program slower, 60.2 ms instead of 38. Both runs wrote to the same file, `default_462578512275216398_0.profraw`. The rustc book: "Running an instrumented binary multiple times, on the other hand, will re-use the respective .profraw files, updating them in place."
- Step 3: `llvm-profdata merge` turns the raw files in `pgo-data` into one `merged.profdata`.
- `llvm-profdata show --topn=3` names the three functions whose code ran most:
  - `_RNvCs79Gv2O5M9l8_5tally4main` is `tally::main` in Rust's symbol mangling: `5tally` and `4main` are the names with their lengths. Its busiest block ran 6,480,056 times: the optimizer inlined `text` and `count_words` into `main`, so the loops over the words are counted there.
  - The sort's `insert_tail`, 76 times, and `Vec`'s `reserve`, 40. Everything else is cold, and the optimizer can now treat it so.
- Step 4: `-Cprofile-use` builds again with the data. `-Cllvm-args=-pgo-warn-missing-function` makes LLVM warn about any function the data doesn't cover, and it printed nothing: the data matches the code. The rustc book's example says that every other rustc flag has to be the same as in step 1: the data only fits code compiled the same way. `-Cllvm-args=-pgo-warn-missing-function` asks for warnings and changes no code, and `--target` and the profile stayed the same.
- Measured: 555,836,573 instructions against 571,151,255, 3% fewer, and 33.7 ms against 35.3. The Performance Book says PGO "can improve runtime speed by 10% or more". This program's hot path is one simple loop that the optimizer already handled well, so there was less to gain.

The data describes the code it came from. Here `count_words` gets a check that skips empty words, and only step 4 runs again, with the old data:

```console runnable
$ sed -n '/^fn count_words/,/^}/p' src/main.rs
fn count_words(text: &str) -> BTreeMap<String, usize> {
    let mut counts = BTreeMap::new();
    for word in text.split_ascii_whitespace() {
        let word = word
            .trim_matches(|c: char| !c.is_alphanumeric())
            .to_lowercase();
        if word.is_empty() {
            continue;
        }
        *counts.entry(word).or_insert(0) += 1;
    }
    counts
}
$ RUSTFLAGS="-Cprofile-use=$PWD/pgo-data/merged.profdata" cargo build --release --target aarch64-unknown-linux-gnu
   Compiling tally v0.1.0 (/home/learner/lab/tally)
warning: tally.535a5738ac6ce9d4-cgu.0: function control flow change detected (hash mismatch) _RNvCs79Gv2O5M9l8_5tally4main Hash = 833271613857540236 up to 50215257 count discarded

warning: `tally` (bin "tally") generated 1 warning
    Finished `release` profile [optimized] target(s) in 2.41s
$ ./target/aarch64-unknown-linux-gnu/release/tally
the 301290
rust 139990
compiler 105216
took 42.9ms
```

- The build succeeds, with a warning: `function control flow change detected (hash mismatch)` for `tally::main`, where `count_words` is inlined. LLVM fingerprints each function's branches, and the data for this one no longer matches.
- `up to 50215257 count discarded`: the counts recorded for `main`, nearly all of the 50,215,803 in the file, are thrown away. The build is optimized as if there were no data for it.
- So the four steps belong together, in one script, run again after every change to the code. And the runs in step 2 have to be typical: optimizing for work users don't do can make the program slower for the work they do.

## Summary

| Setting | What it did to `tally` |
| --- | --- |
| `--release` instead of `dev` | 10 times faster, a tenth of the size |
| `opt-level` 1, 2, 3 | 1 got most of the gain, 2 and 3 were the same |
| `opt-level = "s"` or `"z"` | Larger and slower here |
| `codegen-units = 1` | 8% fewer instructions, compile slightly slower |
| `lto = "fat"` | 12% fewer instructions, 18% smaller, compile 9 times slower |
| `lto = "off"` | 7% more instructions than the default |
| `panic = "abort"` | A little smaller and faster; a panic ends the process |
| `strip = "symbols"` | A quarter smaller; no names in backtraces |
| `debug = "line-tables-only"` | 5 times larger, same code; files and lines in backtraces |
| `-C target-cpu=native` | No change; not portable |
| PGO | 3% fewer instructions; four steps after every change |

The Performance Book's advice: for speed, "consider all of the following: codegen-units = 1, lto = "fat", an alternative allocator, and panic = "abort"", and for size, "consider opt-level = "z", codegen-units = 1, lto = "fat", panic = "abort", and strip = "symbols"". For this program, one codegen unit and `"z"` didn't help. On another, they may. Measure each.
## Check yourself

```quiz
id: count
question: "Two builds of `tally` take 36.3 ms and 36.4 ms, fastest of five. cachegrind counts 590,890,388 instructions for the first and 627,102,481 for the second. What do the numbers say?"
options:
  - text: "The times are too close to separate the two, and the counts aren't: the second build runs 6% more instructions, every time"
    correct: true
  - text: "The two builds are equally fast, because time is what matters and the counts are an estimate"
    why: "The counts aren't an estimate: the same binary on the same input executes exactly the same instructions on every run. A 0.1 ms gap in time is within run-to-run variation."
  - text: "The second build is faster, because the extra instructions are simpler ones"
    why: "Nothing in a count says how simple the instructions are, and the times don't show the second build ahead either."
explain: "An instruction count doesn't vary from run to run, so small differences show. It isn't the time itself: cache misses and mispredicted branches cost time without adding instructions, so both measures go together."
```

```quiz
id: opt-zero
question: "`CARGO_PROFILE_RELEASE_OPT_LEVEL=0 cargo build --release` gives an unoptimized build that executes 2.9 billion instructions. The dev build, also unoptimized, executes 4.6 billion. Where does the difference come from?"
options:
  - text: "The rest of the release profile: no overflow checks, no debug assertions, which also turn off the standard library's checks of its unsafe operations, and no debug info, which at opt-level 0 keeps every variable in its own stack slot"
    correct: true
  - text: "The release profile always applies some optimizations, whatever `opt-level` says"
    why: "`opt-level = 0` is no optimizations in either profile. Turning `dev`'s other settings off one at a time accounts for the whole difference."
  - text: "The dev build is incremental, and incremental code is slower"
    why: "Measured, incremental compilation made no difference here: the dev build with `incremental = false` ran the same number of instructions."
explain: "Debug assertions cost 754 million instructions and debug info 844 million, overflow checks only 29 million. A profile is a set of settings, and `opt-level` is only one of them."
```

```quiz
id: lto-off
question: "To speed up compiles, a project sets `lto = \"off\"` in `[profile.release]`. What does that change compared with leaving `lto` out?"
options:
  - text: "It turns off the thin local LTO that the default, `false`, does across the crate's codegen units, so the code can get slower"
    correct: true
  - text: "Nothing: `\"off\"` and `false` are two names for the same setting"
    why: "The Cargo book separates them: `false` still runs thin LTO inside the crate. For `tally`, `\"off\"` ran 688 million instructions against 641 million."
  - text: "It turns off the LTO that the release profile does across all crates by default"
    why: "The release profile doesn't do LTO across crates by default. That's `lto = \"thin\"` or `\"fat\"`, which have to be set."
explain: "`lto = false` is the default and costs little compile time. `\"off\"` saved 0.02 seconds here, and cost 7% more instructions."
```

```quiz
id: abort
question: "With `panic = \"abort\"` in `[profile.release]`, a release build panics. What happens?"
options:
  - text: "The panic message prints, then the process ends at once with `SIGABRT`, exit status 134, and no `drop` runs"
    correct: true
  - text: "The process ends with no message, because printing the message would need unwinding"
    why: "The panic hook prints the message first, and only then does the process abort: the capture shows the message, then `Aborted`."
  - text: "The thread that panicked ends, and the other threads keep running"
    why: "That's unwinding, the default. With `abort`, the whole process ends, with every thread in it."
explain: "134 is 128 plus 6, the number of `SIGABRT`. `cargo test` still unwinds whatever this setting says, so a failing test doesn't end the test run."
```

```quiz
id: strip
question: "A command-line tool ships with `strip = \"symbols\"`. A user reports a panic and sends the output with `RUST_BACKTRACE=1`. What does the report contain?"
options:
  - text: "The panic message and its place in the source, and a backtrace with no frames"
    correct: true
  - text: "The full backtrace, because `RUST_BACKTRACE=1` reads the names from the source"
    why: "The backtrace gets function names from the binary's symbol table, and `strip = \"symbols\"` removed it. The source isn't on the user's machine."
  - text: "Nothing, because a stripped binary can't print panic messages"
    why: "The message and the `src/main.rs:43:28` location are compiled into the program as data. Only the frames are gone."
explain: "That's the trade the rustc book warns about: a quarter off the size, and no names in crash reports. Without the setting, a release build strips only debug info, `-C strip=debuginfo`, and keeps the symbols."
```

```quiz
id: inherits
question: "`[profile.bench-local]` has `inherits = \"release\"` and `debug = \"line-tables-only\"`. Where does `cargo build --profile bench-local` put the binary, and with which settings?"
options:
  - text: "In `target/bench-local`, with every release setting, including the ones in `[profile.release]`, plus line tables"
    correct: true
  - text: "In `target/release`, because the profile inherits from release"
    why: "Each profile has its own folder, named after it. That's what lets several kinds of build sit side by side."
  - text: "In `target/bench-local`, with the release profile's defaults, but not the settings changed in `[profile.release]`"
    why: "A custom profile inherits the release profile as the project has set it: `small` in the lesson got `lto=fat` and `panic=abort` from `[profile.release]`."
explain: "`cargo build --profile NAME -v` shows the flags a profile gives rustc: the ones it inherited and the ones it set."
```

```quiz
id: env
question: "`Cargo.toml` has `lto = \"fat\"` under `[profile.release]`. What does `CARGO_PROFILE_RELEASE_LTO=thin cargo build --release` build?"
options:
  - text: "A thin LTO build: a profile setting from an environment variable overrides `Cargo.toml`"
    correct: true
  - text: "A fat LTO build: `Cargo.toml` takes priority over the environment"
    why: "The Cargo book says the reverse: settings from a config file or an environment variable override `Cargo.toml`."
  - text: "An error, because the setting is given twice"
    why: "Overriding is the point of the variables: they change one setting for one build, without editing the file."
explain: "That's how the lesson tried every `opt-level` and kind of LTO without touching `Cargo.toml`."
```

```quiz
id: stale-profile
question: "A project uses PGO: its release script builds with `-Cprofile-generate`, runs the program, merges the data and builds with `-Cprofile-use`. A month later, after many code changes, someone runs only the last step with the old `merged.profdata`. What happens?"
options:
  - text: "It builds, with a warning for each function whose code changed, `function control flow change detected (hash mismatch)`, and those functions' counts are discarded"
    correct: true
  - text: "It fails, because the data has to match the code exactly"
    why: "rustc uses what still matches and discards the rest: the build succeeds, with warnings."
  - text: "It works as well as fresh data, because the data records which functions are hot, and that doesn't change"
    why: "The data is per function and per branch of the code it came from. A changed function is a different function to LLVM."
explain: "LLVM fingerprints each function's branches. A function that changed is optimized as if there were no data for it, so the four steps go together, in one script, every time the code changes."
```
## Practice

```task
id: profiles
title: Three profiles for one program
goal: |
  `~/lab/collatz` finds the number below a limit whose Collatz sequence takes the most steps to reach 1: halve the number when it's even, otherwise triple it and add one. Give it three build profiles, in `Cargo.toml`:

  - `release`, tuned for speed: one codegen unit, fat LTO, and abort on panic.
  - `small`, for size: everything `release` has, plus `opt-level = "z"` and the symbols stripped. Its binary comes out smaller than release's.
  - `profiling`, for profilers: everything `release` has, plus line tables, the least debug info that still gives file names and line numbers.

  All three print the same answer: `6171 takes 261 steps` for `collatz 10000`. A release build that panics, on `collatz many`, aborts. Leave `src/main.rs` as it is.
hints:
  - "`[profile.release]` with `codegen-units = 1`, `lto = \"fat\"` and `panic = \"abort\"`."
  - "A custom profile starts from another one: `[profile.small]` with `inherits = \"release\"`, then `opt-level = \"z\"` and `strip = \"symbols\"`. `[profile.profiling]` takes `debug = \"line-tables-only\"`."
  - "`cargo build --profile small -v` shows the `-C` flags each profile gives rustc, and `ls -l target/release/collatz target/small/collatz` compares the sizes."
folder: /home/learner/lab/collatz
setup: |
  if [ ! -e /home/learner/lab/collatz/Cargo.toml ]; then
    mkdir -p /home/learner/lab/collatz/src
    cd /home/learner/lab/collatz
    printf '[package]\nname = "collatz"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    cat > src/main.rs <<'RS'
  //! The number below a limit whose Collatz sequence takes the most steps to reach 1.

  use std::env;
  use std::time::Instant;

  /// How many steps `n` takes to reach 1: halve it when it's even, else triple it and add one.
  fn steps(mut n: u64) -> u32 {
      let mut count = 0;
      while n != 1 {
          n = if n % 2 == 0 { n / 2 } else { 3 * n + 1 };
          count += 1;
      }
      count
  }

  fn main() {
      let limit: u64 = env::args()
          .nth(1)
          .map(|a| a.parse().expect("the limit must be a number"))
          .unwrap_or(1_000_000);
      let start = Instant::now();
      let (best, most) = (1..limit)
          .map(|n| (n, steps(n)))
          .max_by_key(|&(_, s)| s)
          .expect("the limit must be at least 2");
      println!("{best} takes {most} steps");
      eprintln!("took {:.1?}", start.elapsed());
  }
  RS
  fi
checks:
  - name: The release profile has one codegen unit, fat LTO and abort on panic
    run: |
      rm -rf /var/tmp/collatz-probe /var/tmp/collatz-target && mkdir -p /var/tmp/collatz-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/collatz/ /var/tmp/collatz-probe/
      cd /var/tmp/collatz-probe
      log=$(cargo build --offline --release -v --target-dir /var/tmp/collatz-target 2>&1) || { echo "cargo build --release fails: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      f=$(printf '%s\n' "$log" | grep 'Running' | grep -- '--crate-name collatz' | grep -o -E -- '-C [a-z-]+(=[^ ]+)?' | sed 's/^-C //; s/^lto$/lto=fat/')
      y() { printf '%s\n' "$f" | grep -q -x -- "$1" && echo yes || echo no; }
      echo "codegen-units=1: $(y codegen-units=1); lto=fat: $(y lto=fat); panic=abort: $(y panic=abort)"
    expect: "codegen-units=1: yes; lto=fat: yes; panic=abort: yes"
    timeout: 300
  - name: The small profile inherits release, optimizes for size, strips the symbols, and comes out smaller
    run: |
      rm -rf /var/tmp/collatz-probe /var/tmp/collatz-target && mkdir -p /var/tmp/collatz-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/collatz/ /var/tmp/collatz-probe/
      cd /var/tmp/collatz-probe
      cargo build -q --offline --release --target-dir /var/tmp/collatz-target 2>/dev/null || { echo "cargo build --release fails"; exit 0; }
      log=$(cargo build --offline --profile small -v --target-dir /var/tmp/collatz-target 2>&1) || { echo "cargo build --profile small fails: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      f=$(printf '%s\n' "$log" | grep 'Running' | grep -- '--crate-name collatz' | grep -o -E -- '-C [a-z-]+(=[^ ]+)?' | sed 's/^-C //; s/^lto$/lto=fat/')
      y() { printf '%s\n' "$f" | grep -q -x -- "$1" && echo yes || echo no; }
      inherited=no
      [ "$(y codegen-units=1)$(y lto=fat)$(y panic=abort)" = yesyesyes ] && inherited=yes
      small=$(stat -c %s /var/tmp/collatz-target/small/collatz)
      release=$(stat -c %s /var/tmp/collatz-target/release/collatz)
      smaller=no; [ "$small" -lt "$release" ] && smaller=yes
      symbols=some; nm /var/tmp/collatz-target/small/collatz 2>&1 | grep -q 'no symbols' && symbols=none
      echo "opt-level=z: $(y opt-level=z); strip=symbols: $(y strip=symbols); release's settings: $inherited; smaller than release: $smaller; symbols: $symbols"
    expect: "opt-level=z: yes; strip=symbols: yes; release's settings: yes; smaller than release: yes; symbols: none"
    timeout: 300
  - name: The profiling profile inherits release and keeps line tables
    run: |
      rm -rf /var/tmp/collatz-probe /var/tmp/collatz-target && mkdir -p /var/tmp/collatz-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/collatz/ /var/tmp/collatz-probe/
      cd /var/tmp/collatz-probe
      log=$(cargo build --offline --profile profiling -v --target-dir /var/tmp/collatz-target 2>&1) || { echo "cargo build --profile profiling fails: $(printf '%s\n' "$log" | grep -m 1 -E '^error')"; exit 0; }
      f=$(printf '%s\n' "$log" | grep 'Running' | grep -- '--crate-name collatz' | grep -o -E -- '-C [a-z-]+(=[^ ]+)?' | sed 's/^-C //; s/^lto$/lto=fat/')
      y() { printf '%s\n' "$f" | grep -q -x -- "$1" && echo yes || echo no; }
      inherited=no
      [ "$(y codegen-units=1)$(y lto=fat)$(y panic=abort)" = yesyesyes ] && inherited=yes
      lines=no; readelf -S --wide /var/tmp/collatz-target/profiling/collatz | grep -q '\.debug_line' && lines=yes
      echo "debuginfo=line-tables-only: $(y debuginfo=line-tables-only); release's settings: $inherited; .debug_line: $lines"
    expect: "debuginfo=line-tables-only: yes; release's settings: yes; .debug_line: yes"
    timeout: 300
  - name: All three print the same answer, and a panic aborts
    run: |
      rm -rf /var/tmp/collatz-probe /var/tmp/collatz-target && mkdir -p /var/tmp/collatz-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/collatz/ /var/tmp/collatz-probe/
      cd /var/tmp/collatz-probe
      for p in release small profiling; do
        cargo build -q --offline --profile $p --target-dir /var/tmp/collatz-target 2>/dev/null || { echo "cargo build --profile $p fails"; exit 0; }
      done
      t=/var/tmp/collatz-target
      out="release: $($t/release/collatz 10000 2>/dev/null); small: $($t/small/collatz 10000 2>/dev/null); profiling: $($t/profiling/collatz 10000 2>/dev/null)"
      $t/release/collatz many >/dev/null 2>&1
      echo "$out; panic exit status: $?"
    expect: "release: 6171 takes 261 steps; small: 6171 takes 261 steps; profiling: 6171 takes 261 steps; panic exit status: 134"
    timeout: 300
solution: |
  cd /home/learner/lab/collatz
  cat >> Cargo.toml <<'TOML'

  [profile.release]
  codegen-units = 1
  lto = "fat"
  panic = "abort"

  [profile.small]
  inherits = "release"
  opt-level = "z"
  strip = "symbols"

  [profile.profiling]
  inherits = "release"
  debug = "line-tables-only"
  TOML
  cargo build --release
  cargo build --profile small
  cargo build --profile profiling
  ls -l target/release/collatz target/small/collatz target/profiling/collatz
```

```task
id: pgo
title: A profile-guided build in one script
goal: |
  `~/lab/collatz-pgo` holds the same program. Write `pgo.sh`, a script that builds it with profile-guided optimization when it runs from the project's folder as `sh pgo.sh`:

  - It first removes `pgo-data`, so that data from an earlier run never mixes in.
  - It builds a binary with `-Cprofile-generate` that writes its data to `pgo-data`, given as an absolute path, and builds it for the host's target with `--target`, so the build lands in `target/<host>/release`.
  - It runs that binary at least once.
  - It merges the raw data into `pgo-data/merged.profdata` with `llvm-profdata`.
  - It builds again with `-Cprofile-use`, into the same place, so that `target/<host>/release/collatz` is the optimized binary.

  The script works on any machine: it gets the host's target from `rustc --print host-tuple` instead of naming one, and finds `llvm-profdata` in the active toolchain, under `rustc --print sysroot`. Leave `src/main.rs` as it is.
hints:
  - "`host=$(rustc --print host-tuple)`, and `rm -rf \"$PWD/pgo-data\"`. Then `RUSTFLAGS=\"-Cprofile-generate=$PWD/pgo-data\" cargo build --release --target \"$host\"`, and run `./target/$host/release/collatz`."
  - "`\"$(rustc --print sysroot)/lib/rustlib/$host/bin/llvm-profdata\" merge -o \"$PWD/pgo-data/merged.profdata\" \"$PWD/pgo-data\"` merges every `.profraw` file in the folder."
  - "The last build: `RUSTFLAGS=\"-Cprofile-use=$PWD/pgo-data/merged.profdata\" cargo build --release --target \"$host\"`. `set -e` at the top stops the script at the first step that fails."
folder: /home/learner/lab/collatz-pgo
setup: |
  if [ ! -e /home/learner/lab/collatz-pgo/Cargo.toml ]; then
    mkdir -p /home/learner/lab/collatz-pgo/src
    cd /home/learner/lab/collatz-pgo
    printf '[package]\nname = "collatz"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    cat > src/main.rs <<'RS'
  //! The number below a limit whose Collatz sequence takes the most steps to reach 1.

  use std::env;
  use std::time::Instant;

  /// How many steps `n` takes to reach 1: halve it when it's even, else triple it and add one.
  fn steps(mut n: u64) -> u32 {
      let mut count = 0;
      while n != 1 {
          n = if n % 2 == 0 { n / 2 } else { 3 * n + 1 };
          count += 1;
      }
      count
  }

  fn main() {
      let limit: u64 = env::args()
          .nth(1)
          .map(|a| a.parse().expect("the limit must be a number"))
          .unwrap_or(1_000_000);
      let start = Instant::now();
      let (best, most) = (1..limit)
          .map(|n| (n, steps(n)))
          .max_by_key(|&(_, s)| s)
          .expect("the limit must be at least 2");
      println!("{best} takes {most} steps");
      eprintln!("took {:.1?}", start.elapsed());
  }
  RS
  fi
checks:
  - name: pgo.sh has the steps, and names no target of its own
    run: |
      f=/home/learner/lab/collatz-pgo/pgo.sh
      [ -f "$f" ] || { echo "there's no pgo.sh"; exit 0; }
      g() { grep -q -E -- "$1" "$f" && echo yes || echo no; }
      echo "profile-generate: $(g profile-generate); llvm-profdata: $(g llvm-profdata); merge: $(g merge); profile-use: $(g profile-use); target named: $(g '(x86_64|aarch64|i686|armv7)-[a-z0-9_-]*linux')"
    expect: "profile-generate: yes; llvm-profdata: yes; merge: yes; profile-use: yes; target named: no"
  - name: From a fresh copy, pgo.sh clears old data and leaves merged.profdata with counts
    run: |
      rm -rf /var/tmp/collatz-pgo-probe && mkdir -p /var/tmp/collatz-pgo-probe
      rsync -a --exclude target --exclude pgo-data --exclude .git /home/learner/lab/collatz-pgo/ /var/tmp/collatz-pgo-probe/
      cd /var/tmp/collatz-pgo-probe
      [ -f pgo.sh ] || { echo "there's no pgo.sh"; exit 0; }
      mkdir -p pgo-data && echo stale > pgo-data/old.profraw
      sh pgo.sh > /var/tmp/collatz-pgo.log 2>&1 || { echo "sh pgo.sh fails: $(grep -m 1 -E 'error|No such|not found' /var/tmp/collatz-pgo.log)"; exit 0; }
      h=$(rustc --print host-tuple)
      cleared=yes; [ -e pgo-data/old.profraw ] && cleared=no
      raw=no; ls pgo-data/*.profraw >/dev/null 2>&1 && raw=yes
      counted=no
      "$(rustc --print sysroot)/lib/rustlib/$h/bin/llvm-profdata" show pgo-data/merged.profdata 2>/dev/null | grep -q -E '^Maximum function count: [1-9]' && counted=yes
      echo "old data cleared: $cleared; raw data: $raw; merged.profdata with counts: $counted"
    expect: "old data cleared: yes; raw data: yes; merged.profdata with counts: yes"
    timeout: 300
  - name: The binary pgo.sh leaves in target/<host>/release is built with the profile, not instrumented
    run: |
      rm -rf /var/tmp/collatz-pgo-probe && mkdir -p /var/tmp/collatz-pgo-probe
      rsync -a --exclude target --exclude pgo-data --exclude .git /home/learner/lab/collatz-pgo/ /var/tmp/collatz-pgo-probe/
      cd /var/tmp/collatz-pgo-probe
      [ -f pgo.sh ] || { echo "there's no pgo.sh"; exit 0; }
      sh pgo.sh > /var/tmp/collatz-pgo.log 2>&1 || { echo "sh pgo.sh fails: $(grep -m 1 -E 'error|No such|not found' /var/tmp/collatz-pgo.log)"; exit 0; }
      h=$(rustc --print host-tuple)
      bin=target/$h/release/collatz
      [ -x "$bin" ] || { echo "there's no target/<host>/release/collatz"; exit 0; }
      instrumented=no; nm "$bin" 2>/dev/null | grep -q __llvm_profile && instrumented=yes
      used=no
      for fp in $(grep -l -E 'profile-use=' target/$h/release/.fingerprint/collatz-*/bin-collatz.json 2>/dev/null); do
        d=$(basename "$(dirname "$fp")")
        cmp -s "$bin" "target/$h/release/deps/$d" && used=yes
      done
      echo "instrumented: $instrumented; built with -Cprofile-use: $used; output: $("$bin" 10000 2>/dev/null)"
    expect: "instrumented: no; built with -Cprofile-use: yes; output: 6171 takes 261 steps"
    timeout: 300
solution: |
  cd /home/learner/lab/collatz-pgo
  cat > pgo.sh <<'SH'
  #!/bin/sh
  # pgo.sh: builds collatz with profile-guided optimization, into target/<host>/release
  set -e
  host=$(rustc --print host-tuple)
  profdata="$(rustc --print sysroot)/lib/rustlib/$host/bin/llvm-profdata"
  rm -rf "$PWD/pgo-data"
  RUSTFLAGS="-Cprofile-generate=$PWD/pgo-data" cargo build --release --target "$host"
  ./target/"$host"/release/collatz
  ./target/"$host"/release/collatz 200000
  "$profdata" merge -o "$PWD/pgo-data/merged.profdata" "$PWD/pgo-data"
  RUSTFLAGS="-Cprofile-use=$PWD/pgo-data/merged.profdata" cargo build --release --target "$host"
  SH
  sh pgo.sh
```
