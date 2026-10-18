---
id: release-profiles
title: "Release profiles"
summary: "A profile is a set of compiler settings, and `cargo build` and `cargo build --release` use two of them. This lesson reads the flags each profile passes to `rustc` with `cargo build -v`, and times, measures and runs what each setting changes: `opt-level`, debug info and backtraces, overflow checks and debug assertions, unwinding or aborting on a panic, link-time optimization, codegen units and stripping. Then it adds a custom profile with `inherits`, overrides the settings of one dependency and of all of them, and overrides a profile from the environment and the command line."
minutes: 45
objectives:
  - "Read the flags a profile passes to `rustc` with `cargo build -v`"
  - "Customize the dev and release profiles: `opt-level`, `debug`, `overflow-checks`, `debug-assertions`, `panic`, `lto`, `codegen-units` and `strip`"
  - "Add a custom profile with `inherits`, and build with `--profile`"
  - "Override a profile for one package or for every dependency, and from the environment or `--config`"
sources:
  - title: The Rust Programming Language, 14.1 Customizing Builds with Release Profiles
    url: https://doc.rust-lang.org/book/ch14-01-release-profiles.html
  - title: The Cargo Book, Profiles
    url: https://doc.rust-lang.org/cargo/reference/profiles.html
  - title: The Cargo Book, Configuration, Environment variables
    url: https://doc.rust-lang.org/cargo/reference/config.html#environment-variables
resources:
  - title: The rustc book, Codegen Options
    url: https://doc.rust-lang.org/rustc/codegen-options/index.html
    kind: reference
    note: "Every `-C` flag that a profile setting turns into: `opt-level`, `debuginfo`, `overflow-checks`, `panic`, `lto`, `codegen-units`, `strip` and the rest."
  - title: The Rust Performance Book, Build Configuration
    url: https://nnethercote.github.io/perf-book/build-configuration.html
    kind: guide
    note: "Which profile settings make a program faster or smaller, or a build quicker, with measurements and their costs."
---

## Two profiles you already use

The Book: "Cargo has two main profiles: the dev profile Cargo uses when you run cargo build, and the release profile Cargo uses when you run cargo build --release." A new package, `profiles`, whose program adds up a number for each of 300 million steps and prints how long that took:

```console runnable
$ cargo new profiles
    Creating binary (application) `profiles` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::hint::black_box;
use std::time::Instant;

fn main() {
    let start = Instant::now();
    let mut sum: u64 = 0;
    for i in 0..black_box(300_000_000u64) {
        sum = sum.wrapping_add(i * i % 7);
    }
    println!("sum {sum} in {:.2?}", start.elapsed());
}
$ cargo build
   Compiling profiles v0.1.0 (/home/learner/lab/profiles)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.11s
$ cargo build --release
   Compiling profiles v0.1.0 (/home/learner/lab/profiles)
    Finished `release` profile [optimized] target(s) in 0.06s
$ ls target
CACHEDIR.TAG
debug
release
```

- `std::hint::black_box` hides the number `300_000_000` from the optimizer, so it can't compute the sum while compiling. The loop runs when the program runs, in both builds.
- `cargo build` ends with `Finished `dev` profile [unoptimized + debuginfo]`: the profile's name, and in brackets what it does. `cargo build --release` ends with `Finished `release` profile [optimized]`.
- Each profile has a folder in `target`: `debug` for dev, and `release`. The two builds don't overwrite each other.

## The flags a profile passes

Cargo turns a profile's settings into options for `rustc`, the compiler. `cargo build -v` prints each command it runs:

```console runnable
$ cargo clean
     Removed 39 files, 10.0MiB total
$ cargo build -v
   Compiling profiles v0.1.0 (/home/learner/lab/profiles)
     Running `/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/bin/rustc --crate-name profiles --edition=2024 src/main.rs --error-format=json --json=diagnostic-rendered-ansi,artifacts,future-incompat --crate-type bin --emit=dep-info,link -C embed-bitcode=no -C debuginfo=2 --check-cfg 'cfg(docsrs,test)' --check-cfg 'cfg(feature, values())' -C metadata=0328be2d2ecdf1a9 -C extra-filename=-3b4902e5d24801d9 --out-dir /home/learner/lab/profiles/target/debug/deps -C incremental=/home/learner/lab/profiles/target/debug/incremental -L dependency=/home/learner/lab/profiles/target/debug/deps`
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
$ cargo build --release -v
   Compiling profiles v0.1.0 (/home/learner/lab/profiles)
     Running `/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/bin/rustc --crate-name profiles --edition=2024 src/main.rs --error-format=json --json=diagnostic-rendered-ansi,artifacts,future-incompat --crate-type bin --emit=dep-info,link -C opt-level=3 -C embed-bitcode=no --check-cfg 'cfg(docsrs,test)' --check-cfg 'cfg(feature, values())' -C metadata=1618d27fd7ebd2e9 -C extra-filename=-d9d7768f4cd09276 --out-dir /home/learner/lab/profiles/target/release/deps -C strip=debuginfo -L dependency=/home/learner/lab/profiles/target/release/deps`
    Finished `release` profile [optimized] target(s) in 0.05s
```

- `cargo clean` removes `target`, so both builds compile again and print their commands.
- `Running `.../rustc --crate-name profiles ...``: the whole command, one line. The options that come from the profile are the `-C` ones, the codegen options.
- The dev build has `-C debuginfo=2`: full debug information. It has no `-C opt-level`, because `rustc`'s own default is 0, no optimization, and that's dev's.
- The release build has `-C opt-level=3` and `-C strip=debuginfo`, and no `-C debuginfo`: no debug information, and the standard library's own debug information stripped.
- `--out-dir .../target/debug/deps` and `.../target/release/deps`: the folders of the last section.

The rest of this lesson filters these lines down to the crate's name and its `-C` options for the settings it changes: `grep -E -o` prints each match on a line of its own.

## opt-level

The two programs, run:

```console runnable
$ ./target/debug/profiles
sum 600000001 in 1.79s
$ ./target/release/profiles
sum 600000001 in 128.59ms
```

- The dev build took `1.79s`, the release build `128.59ms`: 14 times faster, with the same code and the same sum.
- The Book: "Applying more optimizations extends compiling time, so if you're in development and compiling your code often, you'll want fewer optimizations to compile faster even if the resultant code runs slower."

A `[profile.NAME]` table in `Cargo.toml` changes the settings it names, and keeps the defaults for the others. The Book's example, `opt-level = 1` in dev:

```console runnable
$ cat Cargo.toml
[package]
name = "profiles"
version = "0.1.0"
edition = "2024"

[dependencies]

[profile.dev]
opt-level = 1
$ cargo build -v 2>&1 | grep -E -o -- '--crate-name [a-z_]+|-C (opt-level|debuginfo|debug-assertions|overflow-checks|strip|lto|codegen-units|panic)[^ ]*'
--crate-name profiles
-C opt-level=1
-C debuginfo=2
-C debug-assertions=on
$ ./target/debug/profiles
sum 600000001 in 181.28ms
```

- `-C opt-level=1` is new.
- So is `-C debug-assertions=on`. `rustc` turns debug assertions on by itself when it doesn't optimize, so the plain dev build didn't need the flag. With `opt-level = 1`, Cargo passes it to keep dev's debug assertions on.
- `181.28ms`: most of release's speed. The Cargo Book's levels are `0` to `3`, plus `"s"` and `"z"`, which "optimize for binary size". It warns: "There may be surprising results, such as level 3 being slower than 2, or the "s" and "z" levels not being necessarily smaller." Measure.

The rest of the lesson puts `Cargo.toml` back as `cargo new` wrote it before each change, so each section changes one thing.

## Debug info and backtraces

Debug information maps the machine code back to the source: files, lines, variables, types. The two builds, measured:

```console runnable
$ cargo build -q
$ ls -l target/debug/profiles target/release/profiles
-rwxr-xr-x 2 learner learner 4645000 Oct 14 20:44 target/debug/profiles
-rwxr-xr-x 2 learner learner  472392 Oct 14 20:44 target/release/profiles
$ readelf -S target/debug/profiles | grep -o '\.debug_[a-z]*'
.debug_gdb
.debug_aranges
.debug_info
.debug_abbrev
.debug_line
.debug_frame
.debug_str
.debug_loc
.debug_ranges
$ readelf -S target/release/profiles | grep -c '\.debug_'
0
```

- The dev binary is 4,645,000 bytes, and the release one 472,392: almost 10 times smaller.
- `readelf -S` lists a binary's sections. The dev binary has nine `.debug_` sections, `.debug_info` and `.debug_line` among them. The release binary has none.

What debug information gives you is backtraces with lines. A program that parses `"twelve"` as a number:

```console runnable
$ cat src/main.rs
fn parse(text: &str) -> u32 {
    text.parse().expect("not a number")
}

fn main() {
    println!("{}", parse("12"));
    println!("{}", parse("twelve"));
}
$ cargo build -q
$ cargo build -q --release
$ RUST_BACKTRACE=1 ./target/debug/profiles
12

thread 'main' (362808) panicked at src/main.rs:2:18:
not a number: ParseIntError { kind: InvalidDigit }
stack backtrace:
   0: __rustc::rust_begin_unwind
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/std/src/panicking.rs:679:5
   1: core::panicking::panic_fmt
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/panicking.rs:80:14
   2: core::result::unwrap_failed
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/result.rs:1871:5
   3: <core::result::Result<u32, core::num::error::ParseIntError>>::expect
             at /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/result.rs:1184:23
   4: profiles::parse
             at ./src/main.rs:2:18
   5: profiles::main
             at ./src/main.rs:7:20
   6: <fn() as core::ops::function::FnOnce<()>>::call_once
             at /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ops/function.rs:250:5
note: Some details are omitted, run with `RUST_BACKTRACE=full` for a verbose backtrace.
$ RUST_BACKTRACE=1 ./target/release/profiles
12

thread 'main' (362810) panicked at src/main.rs:2:18:
not a number: ParseIntError { kind: InvalidDigit }
stack backtrace:
   0: __rustc::rust_begin_unwind
   1: core::panicking::panic_fmt
   2: core::result::unwrap_failed
   3: profiles::main
note: Some details are omitted, run with `RUST_BACKTRACE=full` for a verbose backtrace.
```

- Both panic with the same message: `panicked at src/main.rs:2:18`. That location is compiled into the panic itself, so it's there without debug information.
- `RUST_BACKTRACE=1` prints the calls that led to the panic. In the dev build, each frame has an `at` line: `profiles::parse` at `./src/main.rs:2:18`, and `profiles::main` at `./src/main.rs:7:20`.
- In the release build, the frames have no `at` lines. And `profiles::parse` is gone: the optimizer inlined it into `main`.

`debug` takes levels. `"line-tables-only"` is the Cargo Book's "minimal amount of debug info for backtraces with filename/line number info, but not anything else, i.e. no variable or function parameter info":

```console runnable
$ tail -2 Cargo.toml
[profile.release]
debug = "line-tables-only"
$ cargo build --release -v 2>&1 | grep -E -o -- '--crate-name [a-z_]+|-C (opt-level|debuginfo|debug-assertions|overflow-checks|strip|lto|codegen-units|panic)[^ ]*'
--crate-name profiles
-C opt-level=3
-C debuginfo=line-tables-only
$ RUST_BACKTRACE=1 ./target/release/profiles
12

thread 'main' (362837) panicked at src/main.rs:2:18:
not a number: ParseIntError { kind: InvalidDigit }
stack backtrace:
   0: __rustc::rust_begin_unwind
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/std/src/panicking.rs:679:5
   1: core::panicking::panic_fmt
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/panicking.rs:80:14
   2: core::result::unwrap_failed
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/result.rs:1871:5
   3: expect<u32, core::num::error::ParseIntError>
             at /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/result.rs:1184:23
   4: parse
             at ./src/main.rs:2:18
   5: main
             at ./src/main.rs:7:20
   6: call_once<fn(), ()>
             at /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ops/function.rs:250:5
note: Some details are omitted, run with `RUST_BACKTRACE=full` for a verbose backtrace.
$ ls -l target/release/profiles
-rwxr-xr-x 2 learner learner 4623664 Oct 14 20:44 target/release/profiles
```

- `-C debuginfo=line-tables-only`, and no `-C strip=debuginfo`: Cargo strips the standard library's debug information only when the profile asks for none.
- The backtrace has its `at` lines back, with `parse` at `./src/main.rs:2:18`. Frames are named without their paths, `parse` and `main`: line tables don't carry them.
- The binary is 4,623,664 bytes, near the dev build's size. Most of it is the standard library's debug information, which is now kept.

## overflow-checks and debug-assertions

A program that adds 1 to a `u8` from its first argument, and asserts that the result is bigger:

```console runnable
$ cat src/main.rs
use std::env;

fn main() {
    let n: u8 = env::args().nth(1).unwrap().parse().unwrap();
    let next = n + 1;
    debug_assert!(next > n, "{next} isn't more than {n}");
    println!("{n} + 1 = {next}");
}
$ cargo build -q
$ cargo build -q --release
$ ./target/debug/profiles 254
254 + 1 = 255
$ ./target/debug/profiles 255

thread 'main' (362900) panicked at src/main.rs:5:16:
attempt to add with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ ./target/release/profiles 255
255 + 1 = 0
```

- `254 + 1 = 255`: the largest `u8`.
- `255` in the dev build panics: `attempt to add with overflow`, at line 5, the addition.
- `255` in the release build prints `255 + 1 = 0`. The addition wrapped around, and `debug_assert!` didn't run: it's compiled only when debug assertions are on.

Two settings control this: `debug-assertions`, which turns `debug_assert!` and `cfg(debug_assertions)` on, and `overflow-checks`. Each turned on in the release profile:

```console runnable
$ tail -2 Cargo.toml
[profile.release]
debug-assertions = true
$ cargo build --release -v 2>&1 | grep -E -o -- '--crate-name [a-z_]+|-C (opt-level|debuginfo|debug-assertions|overflow-checks|strip|lto|codegen-units|panic)[^ ]*'
--crate-name profiles
-C opt-level=3
-C debug-assertions=on
-C overflow-checks=off
-C strip=debuginfo
$ ./target/release/profiles 255

thread 'main' (362928) panicked at src/main.rs:6:5:
0 isn't more than 255
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ tail -2 Cargo.toml
[profile.release]
overflow-checks = true
$ cargo build --release -v 2>&1 | grep -E -o -- '--crate-name [a-z_]+|-C (opt-level|debuginfo|debug-assertions|overflow-checks|strip|lto|codegen-units|panic)[^ ]*'
--crate-name profiles
-C opt-level=3
-C overflow-checks=on
-C strip=debuginfo
$ ./target/release/profiles 255

thread 'main' (362954) panicked at src/main.rs:5:16:
attempt to add with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `debug-assertions = true` passes `-C debug-assertions=on`, and `-C overflow-checks=off` too. Without that flag, `rustc` would check overflow whenever debug assertions are on; release's `overflow-checks` is `false`, so Cargo says so.
- The addition wrapped to 0 again, and the assertion caught it: `0 isn't more than 255`, at line 6.
- `overflow-checks = true` passes `-C overflow-checks=on`, and the addition panics as in dev: `attempt to add with overflow`.

`overflow-checks = true` in release is a choice some projects make: a wrong number becomes a panic, at the cost of a check on each addition.

## panic: unwind or abort

A value whose `Drop` prints, and a panic while it's alive. The release profile aborts on a panic:

```console runnable
$ cat src/main.rs
struct Guard;

impl Drop for Guard {
    fn drop(&mut self) {
        println!("Guard dropped");
    }
}

fn main() {
    let _guard = Guard;
    panic!("something went wrong");
}
$ tail -2 Cargo.toml
[profile.release]
panic = "abort"
$ cargo build -q
$ cargo build --release -v 2>&1 | grep -E -o -- '--crate-name [a-z_]+|-C (opt-level|debuginfo|debug-assertions|overflow-checks|strip|lto|codegen-units|panic)[^ ]*'
--crate-name profiles
-C opt-level=3
-C panic=abort
-C strip=debuginfo
$ ./target/debug/profiles; echo "exit $?"

thread 'main' (363007) panicked at src/main.rs:11:5:
something went wrong
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
Guard dropped
exit 101
$ ./target/release/profiles; echo "exit $?"

thread 'main' (363009) panicked at src/main.rs:11:5:
something went wrong
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
Aborted
exit 134
```

- The release build passed `-C panic=abort`.
- The dev build unwound: it printed the panic, then `Guard dropped` as the stack unwound and dropped `_guard`, and exited with 101, a panic's exit status.
- The release build printed the panic, then `Aborted`: the process ended at once. `Guard` was never dropped. Its exit status is 134: 128 plus 6, the number of `SIGABRT`, the signal that ended it.
- The Book, in 9.1: "If in your project you need to make the resultant binary as small as possible, you can switch from unwinding to aborting upon a panic by adding panic = 'abort' to the appropriate [profile] sections". Nothing runs after the panic: no `Drop`, and no `catch_unwind`.

Tests don't follow it. `panic = "abort"` in dev, and a test that expects a panic:

```console runnable
$ cat src/main.rs
fn main() {
    println!("{}", half(10));
}

fn half(n: u32) -> u32 {
    assert!(n % 2 == 0, "{n} is odd");
    n / 2
}

#[test]
#[should_panic(expected = "is odd")]
fn half_of_odd_panics() {
    half(3);
}
$ tail -2 Cargo.toml
[profile.dev]
panic = "abort"
$ cargo build -v 2>&1 | grep -E -o -- '--crate-name [a-z_]+|-C (opt-level|debuginfo|debug-assertions|overflow-checks|strip|lto|codegen-units|panic)[^ ]*'
--crate-name profiles
-C panic=abort
-C debuginfo=2
$ cargo test
   Compiling profiles v0.1.0 (/home/learner/lab/profiles)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.10s
     Running unittests src/main.rs (target/debug/deps/profiles-eb3c9901e3e0a026)

running 1 test
test half_of_odd_panics - should panic ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ touch src/main.rs; cargo test -v 2>&1 | grep -E -o -- '--crate-name [a-z_]+|-C (opt-level|debuginfo|debug-assertions|overflow-checks|strip|lto|codegen-units|panic)[^ ]*'
--crate-name profiles
-C debuginfo=2
```

- `cargo build -v` passes `-C panic=abort`.
- `cargo test` ran the test with the `test` profile, which inherits dev's settings, and the test passed: `half(3)` panicked, and the test harness caught the panic.
- `cargo test -v` passed no `-C panic`. The Cargo Book: "Tests, benchmarks, build scripts, and proc macros ignore the panic setting. The rustc test harness currently requires unwind behavior."

## lto, codegen-units and strip

A program that counts words, built with release's defaults, then with three settings changed:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let text = std::env::args().skip(1).collect::<Vec<_>>().join(" ");
    let mut counts: HashMap<&str, usize> = HashMap::new();
    for word in text.split_whitespace() {
        *counts.entry(word).or_default() += 1;
    }
    let mut words: Vec<_> = counts.into_iter().collect();
    words.sort();
    println!("{words:?}");
}
$ cargo build --release
   Compiling profiles v0.1.0 (/home/learner/lab/profiles)
    Finished `release` profile [optimized] target(s) in 0.16s
$ ./target/release/profiles a b a
[("a", 2), ("b", 1)]
$ ls -l target/release/profiles
-rwxr-xr-x 2 learner learner 546456 Oct 14 20:44 target/release/profiles
$ tail -4 Cargo.toml
[profile.release]
lto = true
codegen-units = 1
strip = true
$ cargo build --release -v 2>&1 | grep -E -o -- '--crate-name [a-z_]+|-C (opt-level|debuginfo|debug-assertions|overflow-checks|strip|lto|codegen-units|panic)[^ ]*'
--crate-name profiles
-C opt-level=3
-C lto
-C codegen-units=1
-C strip=symbols
$ ls -l target/release/profiles
-rwxr-xr-x 2 learner learner 332648 Oct 14 20:44 target/release/profiles
$ nm target/release/profiles | wc -l
nm: target/release/profiles: no symbols
0
$ ./target/release/profiles a b a
[("a", 2), ("b", 1)]
```

- The release build is 546,456 bytes.
- `lto = true` passes `-C lto`: link-time optimization. The Cargo Book: "true or "fat": Performs "fat" LTO which attempts to perform optimizations across all crates within the dependency graph." Across crates means the standard library's code too, so code the program never calls can be dropped.
- `codegen-units = 1` passes `-C codegen-units=1`. Release's default is 16: the crate is split into 16 parts that compile in parallel. The Cargo Book: "More code generation units allows more of a crate to be processed in parallel possibly reducing compile time, but may produce slower code."
- `strip = true` passes `-C strip=symbols`, which removes the symbol table, the names of the functions, as well. The Cargo Book: "strip = true is equivalent to strip = "symbols"."
- The binary is 332,648 bytes, and `nm` finds `no symbols`. The program counts the same.

The price is build time: a crate with many dependencies links much more slowly with fat LTO and one codegen unit. That's a reason to keep them out of the release profile you build every day, and put them in a profile of their own.

## Custom profiles

The Cargo Book: "When defining a custom profile, you must specify the inherits key to specify which profile the custom profile inherits settings from when the setting is not specified." A profile `dist`, release plus the three settings:

```console runnable
$ cat Cargo.toml
[package]
name = "profiles"
version = "0.1.0"
edition = "2024"

[dependencies]

[profile.dist]
inherits = "release"
lto = true
codegen-units = 1
strip = true
$ cargo build --release
    Finished `release` profile [optimized] target(s) in 0.00s
$ cargo build --profile dist
   Compiling profiles v0.1.0 (/home/learner/lab/profiles)
    Finished `dist` profile [optimized] target(s) in 1.28s
$ ls target
CACHEDIR.TAG
debug
dist
release
$ ls -l target/release/profiles target/dist/profiles
-rwxr-xr-x 2 learner learner 332648 Oct 14 20:44 target/dist/profiles
-rwxr-xr-x 2 learner learner 546456 Oct 14 20:44 target/release/profiles
$ cargo build --profile fast
error: profile `fast` is not defined
$ tail -2 Cargo.toml
[profile.dist]
lto = true
$ cargo build --profile dist
error: profile `dist` is missing an `inherits` directive (`inherits` is required for all profiles except `dev` or `release`)
```

- `cargo build --profile dist` printed `Finished `dist` profile [optimized]`.
- `target/dist` is new. The Cargo Book: "The output for each profile will be placed in a directory of the same name as the profile in the target directory."
- `target/release/profiles` is 546,456 bytes, and `target/dist/profiles` 332,648: release kept its defaults, and `dist` has its own settings.
- `--profile fast` names no profile: `error: profile `fast` is not defined`.
- `dist` without `inherits`: `error: profile `dist` is missing an `inherits` directive (`inherits` is required for all profiles except `dev` or `release`)`.

Cargo has two more profiles of its own, each inheriting: `test`, from dev, for `cargo test`, and `bench`, from release, for `cargo bench`. `--release` is `--profile release`.

## Settings for one package

A profile applies to every crate in the build, dependencies too. `[profile.dev.package.NAME]` changes the settings for one. A library, `checksum`, in its own folder, and `profiles` depending on it by path:

```console runnable
$ cargo new --lib fastdeps/checksum
    Creating library `checksum` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn main() {
    let text = std::env::args().skip(1).collect::<Vec<_>>().join(" ");
    println!("{}", checksum::checksum(text.as_bytes()));
}
$ cat Cargo.toml
[package]
name = "profiles"
version = "0.1.0"
edition = "2024"

[dependencies]
checksum = { path = "../fastdeps/checksum" }

[profile.dev.package.checksum]
opt-level = 3
$ cargo build -v 2>&1 | grep -E -o -- '--crate-name [a-z_]+|-C (opt-level|debuginfo|debug-assertions|overflow-checks|strip|lto|codegen-units|panic)[^ ]*'
--crate-name checksum
-C opt-level=3
-C debuginfo=2
-C debug-assertions=on
--crate-name profiles
-C debuginfo=2
$ ./target/debug/profiles hello
532
$ tail -2 Cargo.toml
[profile.dev.package."*"]
opt-level = 3
$ cargo clean -q
$ cargo build -v 2>&1 | grep -E -o -- '--crate-name [a-z_]+|-C (opt-level|debuginfo|debug-assertions|overflow-checks|strip|lto|codegen-units|panic)[^ ]*'
--crate-name checksum
-C opt-level=3
-C debuginfo=2
-C debug-assertions=on
--crate-name profiles
-C debuginfo=2
$ tail -2 Cargo.toml
[profile.dev.package.profiles]
opt-level = 3
$ cargo clean -q
$ cargo build -v 2>&1 | grep -E -o -- '--crate-name [a-z_]+|-C (opt-level|debuginfo|debug-assertions|overflow-checks|strip|lto|codegen-units|panic)[^ ]*'
--crate-name checksum
-C debuginfo=2
--crate-name profiles
-C opt-level=3
-C debuginfo=2
-C debug-assertions=on
$ tail -2 Cargo.toml
[profile.dev.package.checksun]
opt-level = 3
$ cargo build
warning: profile package spec `checksun` in profile `dev` did not match any packages

help: a package with a similar name exists: `checksum`
   Compiling profiles v0.1.0 (/home/learner/lab/profiles)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
$ tail -2 Cargo.toml
[profile.dev.package.checksum]
panic = "abort"
$ cargo build
error: failed to parse manifest at `/home/learner/lab/profiles/Cargo.toml`

Caused by:
  `panic` may not be specified in a `package` profile
```

- `[profile.dev.package.checksum]` with `opt-level = 3`: `checksum` was compiled with `-C opt-level=3`, and `profiles` without. The dev build still has the debug info and the checks, and its slow dependency runs at release speed.
- `[profile.dev.package."*"]` does the same for every dependency, `checksum` and any added later. The Cargo Book: "To override the settings for all dependencies (but not any workspace member), use the "*" package name".
- `[profile.dev.package.profiles]` names the package itself, which an override can do too.
- A name that matches nothing is a warning, `did not match any packages`, with the name it may have meant: `a package with a similar name exists: `checksum``.
- `panic` in a package override is an error: `panic may not be specified in a package profile`. The Cargo Book: "Overrides cannot specify the panic, lto, or rpath settings." A program unwinds or aborts as a whole.

The Cargo Book on generic code: "The location where generic code is instantiated will influence the optimization settings used for that generic code." A dependency's generic function, called by your crate, is compiled in your crate, with your crate's settings.

A dependency can't set a profile for you. `checksum`'s own `Cargo.toml`, with a `[profile.dev]`:

```console runnable
$ cat ../fastdeps/checksum/Cargo.toml
[package]
name = "checksum"
version = "0.1.0"
edition = "2024"

[dependencies]

[profile.dev]
opt-level = 2
$ cargo clean -q
$ cargo build -v 2>&1 | grep -E -o -- '--crate-name [a-z_]+|-C (opt-level|debuginfo|debug-assertions|overflow-checks|strip|lto|codegen-units|panic)[^ ]*'
--crate-name checksum
-C debuginfo=2
--crate-name profiles
-C debuginfo=2
```

- `opt-level = 2` in `checksum`'s manifest, and `checksum` was compiled with no `-C opt-level`. The Cargo Book: "Cargo only looks at the profile settings in the Cargo.toml manifest at the root of the workspace. Profile settings defined in dependencies will be ignored."

## From the environment and the command line

The Cargo Book: "Specifying a profile in a config file or environment variable will override the settings from Cargo.toml." Every setting has an environment variable, `CARGO_PROFILE_<name>_<setting>` in capitals, and `--config` takes the setting as TOML:

```console runnable
$ cargo build -q --release
$ touch src/main.rs; CARGO_PROFILE_RELEASE_OPT_LEVEL=1 cargo build --release -v 2>&1 | grep -E -o -- '--crate-name [a-z_]+|-C (opt-level|debuginfo|debug-assertions|overflow-checks|strip|lto|codegen-units|panic)[^ ]*'
--crate-name checksum
-C opt-level=1
-C strip=debuginfo
--crate-name profiles
-C opt-level=1
-C strip=debuginfo
$ touch src/main.rs; cargo build --release -v --config 'profile.release.lto=true' 2>&1 | grep -E -o -- '--crate-name [a-z_]+|-C (opt-level|debuginfo|debug-assertions|overflow-checks|strip|lto|codegen-units|panic)[^ ]*'
--crate-name checksum
-C opt-level=3
-C strip=debuginfo
--crate-name profiles
-C opt-level=3
-C lto
-C strip=debuginfo
```

- `CARGO_PROFILE_RELEASE_OPT_LEVEL=1` compiled both crates with `-C opt-level=1`, for this one command. `touch src/main.rs` makes Cargo compile `profiles` again, so there's a command to read.
- `--config 'profile.release.lto=true'` passed `-C lto` to `profiles`, the crate that links the program, and not to `checksum`: LTO runs when the program is linked.

A CI job can build with a different profile setting this way, without changing `Cargo.toml`. The next lessons read `.cargo/config.toml` too, where the same keys can live.

## Check yourself

```quiz
id: where-is-release
question: "`cargo build --profile dist` succeeds. Where is the binary?"
options:
  - text: "In `target/dist`"
    correct: true
  - text: "In `target/release`, because `dist` inherits from release"
    why: "`inherits` copies settings, not the folder. \"The output for each profile will be placed in a directory of the same name as the profile in the target directory.\""
  - text: "In `target/debug`, because only `--release` builds into its own folder"
    why: "Each profile has a folder: `ls target` listed `debug`, `dist` and `release`."
explain: "`target/release/profiles` and `target/dist/profiles` were two different binaries, 546,456 and 332,648 bytes."
```

```quiz
id: assertions-overflow
question: "The release profile has `debug-assertions = true` and nothing else. What does `255u8 + 1` do in a release build?"
options:
  - text: "Wraps to 0: Cargo passes `-C overflow-checks=off` with it"
    correct: true
  - text: "Panics with `attempt to add with overflow`, because debug assertions check overflow"
    why: "`rustc` alone would, and Cargo keeps release's `overflow-checks = false`: `cargo build -v` showed `-C debug-assertions=on -C overflow-checks=off`."
  - text: "It doesn't compile: the constant overflows"
    why: "The `u8` came from an argument, at run time. The program printed `0 isn't more than 255`: the sum was 0."
explain: "The two settings are separate. `overflow-checks = true` made the addition panic."
```

```quiz
id: abort-drop
question: "With `panic = \"abort\"`, a function panics while a value with a `Drop` that writes a file is alive. What happens to the file?"
options:
  - text: "Nothing is written: the process ends without running `Drop`"
    correct: true
  - text: "`Drop` runs first, then the process aborts"
    why: "Unwinding is what runs `Drop`. With abort, `Guard dropped` was never printed."
  - text: "It depends on whether the build is dev or release"
    why: "It depends on the profile's `panic` setting. The dev build unwound because only release had `panic = \"abort\"`."
explain: "The process ended with `Aborted` and exit status 134, `SIGABRT`. The unwinding build printed `Guard dropped` and exited with 101."
```

```quiz
id: star-override
question: "`[profile.dev.package.\"*\"]` has `opt-level = 3`. Which crates are optimized in a dev build?"
options:
  - text: "Every dependency, but not the package itself or other workspace members"
    correct: true
  - text: "Every crate in the build"
    why: "\"To override the settings for all dependencies (but not any workspace member), use the \"*\" package name\". `profiles` had no `-C opt-level`."
  - text: "None: `\"*\"` isn't a package name, so Cargo warns and ignores it"
    why: "`checksum` was compiled with `-C opt-level=3`. A misspelled name is what Cargo warns about."
explain: "It's a way to have fast dependencies and a debuggable crate in one build."
```

```quiz
id: dependency-profile
question: "A crate you depend on has `[profile.release] opt-level = \"z\"` in its own `Cargo.toml`. What does your release build use for it?"
options:
  - text: "Your workspace's release profile: the dependency's profile is ignored"
    correct: true
  - text: "`opt-level = \"z\"`, for that crate only"
    why: "\"Profile settings defined in dependencies will be ignored.\" `checksum`'s `opt-level = 2` changed nothing."
  - text: "The higher of the two levels"
    why: "Only the root manifest's profiles count. To change a dependency's settings, override them there, with `[profile.release.package.NAME]`."
explain: "\"Cargo only looks at the profile settings in the Cargo.toml manifest at the root of the workspace.\""
```

```quiz
id: line-tables
question: "Why add `debug = \"line-tables-only\"` to a release profile?"
options:
  - text: "Backtraces get file and line numbers, without the full debug information"
    correct: true
  - text: "It makes the binary smaller than release's default"
    why: "It was 4,623,664 bytes against 472,392: Cargo stopped stripping the standard library's debug information."
  - text: "It turns overflow checks on"
    why: "That's `overflow-checks`. `debug` only controls `-C debuginfo`."
explain: "The release backtrace had `at ./src/main.rs:2:18` again. Without debug information it had no `at` lines."
```

```command
id: build-dist
question: "Build the package with the custom profile `dist`."
accept: ["cargo build --profile dist", "cargo build --profile=dist"]
pattern: '^cargo build( -q| -v)* --profile[ =]dist( -q| -v)*$'
placeholder: cargo build …
```

```command
id: env-opt-level
question: "Run one release build with `opt-level` 2, without changing `Cargo.toml`, using an environment variable."
accept: ["CARGO_PROFILE_RELEASE_OPT_LEVEL=2 cargo build --release"]
pattern: '^CARGO_PROFILE_RELEASE_OPT_LEVEL=2 cargo build( -q| -v)* (--release|--profile[ =]release)( -q| -v)*$'
placeholder: CARGO_… cargo build …
```

## Practice

```task
id: release-panics
title: A release build that stops on overflow
goal: |
  `~/lab/tally` adds up its arguments in a `u8`. In a release build, `tally 200 100` prints `total 44`: the sum wrapped around, and nothing said so. Change its release profile, not its code, so that a release build:

  - panics on overflow, with `attempt to add with overflow`
  - aborts on a panic, with exit status 134, instead of unwinding
  - has file and line numbers in its backtraces, with `debug = "line-tables-only"`, and no more debug information than that

  The dev profile stays as it is: a dev build unwinds, and exits with 101.
hints:
  - "`cargo build --release -v` prints the `-C` flags. Change a setting, `touch src/main.rs`, and read them again."
  - "`debug-assertions = true` doesn't do it: Cargo passes `-C overflow-checks=off` with it."
  - "`RUST_BACKTRACE=1 ./target/release/tally 200 100` should show `at ./src/main.rs:` lines."
folder: /home/learner/lab/tally
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/tally/Cargo.toml ]; then
    pkg /home/learner/lab/tally
    cat > /home/learner/lab/tally/src/main.rs <<'RS'
  use std::env;

  fn main() {
      let mut total: u8 = 0;
      for arg in env::args().skip(1) {
          let n: u8 = arg.parse().expect("each argument is a number from 0 to 255");
          total += n;
      }
      println!("total {total}");
  }
  RS
  fi
checks:
  - name: The release profile passes the four flags
    run: |
      cd /home/learner/lab/tally || exit 1
      touch src/main.rs
      cargo build --release -v 2>&1 | grep -o -E -- '-C (opt-level|debuginfo|debug-assertions|overflow-checks|panic|strip)[^ ]*' | sort
    expect: |
      -C debuginfo=line-tables-only
      -C opt-level=3
      -C overflow-checks=on
      -C panic=abort
    timeout: 120
  - name: A release build adds, and aborts on overflow
    run: |
      cd /home/learner/lab/tally || exit 1
      cargo build --release -q 2>/dev/null || { echo "cargo build --release fails"; exit 0; }
      ./target/release/tally 1 2
      out=$(./target/release/tally 200 100 2>&1); s=$?
      echo "exit $s"
      printf '%s\n' "$out" | grep -o 'attempt to add with overflow'
    expect: |
      total 3
      exit 134
      attempt to add with overflow
    timeout: 120
  - name: Its backtraces have line numbers
    run: |
      cd /home/learner/lab/tally || exit 1
      cargo build --release -q 2>/dev/null || { echo "cargo build --release fails"; exit 0; }
      if RUST_BACKTRACE=1 ./target/release/tally 200 100 2>&1 | grep -q -E 'at \./src/main\.rs:[0-9]+'; then echo lines; else echo "no at ./src/main.rs lines in the backtrace"; fi
    expect: lines
    timeout: 120
  - name: A dev build still unwinds
    run: |
      cd /home/learner/lab/tally || exit 1
      cargo build -q 2>/dev/null || { echo "cargo build fails"; exit 0; }
      ./target/debug/tally 200 100 >/dev/null 2>&1
      echo "exit $?"
    expect: exit 101
    timeout: 120
solution: |
  cd /home/learner/lab/tally
  cat >> Cargo.toml <<'TOML'

  [profile.release]
  overflow-checks = true
  panic = "abort"
  debug = "line-tables-only"
  TOML
  cargo build --release -q
  ./target/release/tally 200 100; echo "exit $?"
```

```task
id: dist-profile
title: A profile for the binaries you ship
goal: |
  `~/lab/wordfreq` counts words. Add a profile `dist` for the builds you ship, so that `cargo build --profile dist` builds `target/dist/wordfreq` with everything the release profile has, plus:

  - fat link-time optimization
  - one codegen unit
  - `opt-level = "s"`
  - the symbols stripped

  The release profile stays as it is: `cargo build --release` still passes only `-C opt-level=3` and `-C strip=debuginfo` of these flags.
hints:
  - "A custom profile needs `inherits`."
  - "`lto = true` is fat LTO, and `strip = true` strips the symbols."
  - "`nm target/dist/wordfreq` should say `no symbols`."
folder: /home/learner/lab/wordfreq
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/wordfreq/Cargo.toml ]; then
    pkg /home/learner/lab/wordfreq
    cat > /home/learner/lab/wordfreq/src/main.rs <<'RS'
  use std::collections::HashMap;

  fn main() {
      let text = std::env::args().skip(1).collect::<Vec<_>>().join(" ");
      let mut counts: HashMap<&str, usize> = HashMap::new();
      for word in text.split_whitespace() {
          *counts.entry(word).or_default() += 1;
      }
      let mut words: Vec<_> = counts.into_iter().collect();
      words.sort();
      println!("{words:?}");
  }
  RS
  fi
checks:
  - name: The dist profile passes its flags
    run: |
      cd /home/learner/lab/wordfreq || exit 1
      touch src/main.rs
      out=$(cargo build --profile dist -v 2>&1)
      printf '%s\n' "$out" | grep -E '^error' | head -3
      printf '%s\n' "$out" | grep -o -E -- '-C (opt-level|debuginfo|debug-assertions|overflow-checks|panic|lto|codegen-units|strip)[^ ]*' | sort
    expect: |
      -C codegen-units=1
      -C lto
      -C opt-level=s
      -C strip=symbols
    timeout: 120
  - name: target/dist/wordfreq counts, with no symbols
    run: |
      cd /home/learner/lab/wordfreq || exit 1
      cargo build --profile dist -q 2>/dev/null || { echo "cargo build --profile dist fails"; exit 0; }
      ./target/dist/wordfreq a b a
      nm target/dist/wordfreq 2>&1 | tail -n 1
    expect: |
      [("a", 2), ("b", 1)]
      nm: target/dist/wordfreq: no symbols
    timeout: 120
  - name: The release profile is as it was
    run: |
      cd /home/learner/lab/wordfreq || exit 1
      touch src/main.rs
      cargo build --release -v 2>&1 | grep -o -E -- '-C (opt-level|debuginfo|debug-assertions|overflow-checks|panic|lto|codegen-units|strip)[^ ]*' | sort
    expect: |
      -C opt-level=3
      -C strip=debuginfo
    timeout: 120
solution: |
  cd /home/learner/lab/wordfreq
  cat >> Cargo.toml <<'TOML'

  [profile.dist]
  inherits = "release"
  lto = true
  codegen-units = 1
  opt-level = "s"
  strip = true
  TOML
  cargo build --profile dist
  ls -l target/dist/wordfreq
```

```task
id: fast-deps
title: Fast dependencies in a debuggable build
goal: |
  `~/lab/scanner` depends on `crc`, a library in `deps/crc`, which checksums its input byte by byte, and is slow in a dev build. In the dev profile, compile every dependency with `opt-level = 3`: `crc`, and any dependency `scanner` gets later. `scanner` itself stays as dev builds it, with no optimization and full debug information.
hints:
  - "`cargo clean` and `cargo build -v` print a command for each crate. `--crate-name crc` is the dependency's."
  - "A package name in `[profile.dev.package.NAME]` changes one package. Another name matches all dependencies."
folder: /home/learner/lab/scanner
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/scanner/Cargo.toml ]; then
    pkg /home/learner/lab/scanner/deps/crc
    cat > /home/learner/lab/scanner/deps/crc/src/lib.rs <<'RS'
  /// The CRC-32 of `data`, as zip and PNG compute it, one bit at a time.
  pub fn crc32(data: &[u8]) -> u32 {
      let mut crc = !0u32;
      for &byte in data {
          crc ^= byte as u32;
          for _ in 0..8 {
              let mask = (crc & 1).wrapping_neg();
              crc = (crc >> 1) ^ (0xEDB8_8320 & mask);
          }
      }
      !crc
  }
  RS
    pkg /home/learner/lab/scanner
    printf 'crc = { path = "deps/crc" }\n' >> /home/learner/lab/scanner/Cargo.toml
    cat > /home/learner/lab/scanner/src/main.rs <<'RS'
  fn main() {
      let data = vec![7u8; 50_000_000];
      println!("{:08x}", crc::crc32(&data));
  }
  RS
  fi
checks:
  - name: crc is optimized, and scanner isn't
    run: |
      cd /home/learner/lab/scanner || exit 1
      cargo clean -q
      out=$(cargo build -v 2>&1)
      printf '%s\n' "$out" | grep -E '^(error|warning)' | head -3
      printf '%s\n' "$out" | grep -E -o -- '--crate-name [a-z_]+|-C (opt-level|debuginfo)[^ ]*'
    expect: |
      --crate-name crc
      -C opt-level=3
      -C debuginfo=2
      --crate-name scanner
      -C debuginfo=2
    timeout: 120
  - name: A dependency added later is optimized too
    run: |
      w=/var/cache/sy-grade/fast-deps
      rm -rf $w && mkdir -p $w || exit 1
      (cd /home/learner/lab/scanner && tar cf - --exclude=./target .) | (cd $w && tar xmf -)
      cd $w || exit 1
      mkdir -p deps/later/src
      printf '[package]\nname = "later"\nversion = "0.1.0"\nedition = "2024"\n' > deps/later/Cargo.toml
      echo 'pub fn one() -> u32 { 1 }' > deps/later/src/lib.rs
      sed -i 's|^\[dependencies\]$|[dependencies]\nlater = { path = "deps/later" }|' Cargo.toml
      out=$(CARGO_TARGET_DIR=$w/target cargo build -v 2>&1)
      printf '%s\n' "$out" | grep -E '^error' | head -3
      printf '%s\n' "$out" | grep -E -o -- '--crate-name [a-z_]+|-C opt-level[^ ]*' | grep -A1 -x -- '--crate-name later'
    expect: |
      --crate-name later
      -C opt-level=3
    timeout: 120
  - name: The scanner runs
    run: |
      cd /home/learner/lab/scanner || exit 1
      cargo run -q 2>&1 | tail -n 1
    expect: a3ec75ef
    timeout: 120
solution: |
  cd /home/learner/lab/scanner
  cat >> Cargo.toml <<'TOML'

  [profile.dev.package."*"]
  opt-level = 3
  TOML
  cargo build -v 2>&1 | grep -E -o -- '--crate-name [a-z_]+|-C opt-level[^ ]*'
  time cargo run -q
```
